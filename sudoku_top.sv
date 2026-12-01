// ============================================================================
// 9x9 Sudoku on VGA (640x480 @ 60 Hz) for Digilent Nexys A7-100T
//
// Controls
//   BTNU / BTND / BTNL / BTNR : move cursor (wraps at edges)
//   Pmod KYPD on JA (top row) : 1-9 writes that digit into the cursor cell,
//                               0 clears the cell,
//                               A solves the board in hardware, B-F ignored
//   BTNC                      : clear all of the player's entries (clues stay)
//   CPU_RESETN (red button)   : reset entire board (puzzle reloaded, cursor home)
//
// Display
//   450x450 grid (50x50 px cells) centred on screen
//   White digits  = given clues (cannot be changed)
//   Cyan digits   = your entries
//   Yellow digits = filled in by the solver (keypad A)
//   Red digits    = conflict in row / column / 3x3 box
//   Green screen border + all LEDs on = solved
// ============================================================================

module sudoku_top (
    input  logic        CLK100MHZ,
    input  logic        CPU_RESETN,
    input  logic        BTNC, BTNU, BTND, BTNL, BTNR,
    input  logic [3:0]  KYPD_ROW,     // [0]=ROW1 ... [3]=ROW4
    output logic [3:0]  KYPD_COL,     // [0]=COL1 ... [3]=COL4
    output logic [3:0]  VGA_R, VGA_G, VGA_B,
    output logic        VGA_HS, VGA_VS,
    output logic [15:0] LED
);

    // ------------------------------------------------------------------
    // Power-on reset + reset button synchronizer
    // ------------------------------------------------------------------
    logic [3:0] por_cnt  = 4'd0;
    logic [1:0] rst_sync = 2'b11;
    always_ff @(posedge CLK100MHZ) begin
        if (por_cnt != 4'hF) por_cnt <= por_cnt + 4'd1;
        rst_sync <= {rst_sync[0], (~CPU_RESETN) | (por_cnt != 4'hF)};
    end
    wire rst = rst_sync[1];

    // ------------------------------------------------------------------
    // 25 MHz pixel enable (100 MHz / 4)
    // ------------------------------------------------------------------
    logic [1:0] div = 2'd0;
    always_ff @(posedge CLK100MHZ) div <= div + 2'd1;
    wire pix_en = (div == 2'd0);

    // ------------------------------------------------------------------
    // VGA timing
    // ------------------------------------------------------------------
    logic [9:0] hc, vc;
    logic       hs, vs, active;

    vga_640x480 u_vga (
        .clk(CLK100MHZ), .rst(rst), .pix_en(pix_en),
        .hc(hc), .vc(vc), .hsync(hs), .vsync(vs), .active(active)
    );

    // ------------------------------------------------------------------
    // Buttons (debounced, one pulse per press)
    // ------------------------------------------------------------------
    logic p_c, p_u, p_d, p_l, p_r;
    debounce u_db_c (.clk(CLK100MHZ), .btn(BTNC), .pulse(p_c));
    debounce u_db_u (.clk(CLK100MHZ), .btn(BTNU), .pulse(p_u));
    debounce u_db_d (.clk(CLK100MHZ), .btn(BTND), .pulse(p_d));
    debounce u_db_l (.clk(CLK100MHZ), .btn(BTNL), .pulse(p_l));
    debounce u_db_r (.clk(CLK100MHZ), .btn(BTNR), .pulse(p_r));

    // ------------------------------------------------------------------
    // Keypad (one pulse per new key press, key = 0..F)
    // ------------------------------------------------------------------
    logic       key_pulse;
    logic [3:0] key_val;

    kypd_scan u_kypd (
        .clk(CLK100MHZ), .row(KYPD_ROW), .col(KYPD_COL),
        .key_pulse(key_pulse), .key_val(key_val)
    );

    // ------------------------------------------------------------------
    // Puzzle: PUZZLE[row][col], 0 = blank
    // ------------------------------------------------------------------
    localparam logic [3:0] PUZZLE [9][9] = '{
        '{4'd5, 4'd3, 4'd0,  4'd0, 4'd7, 4'd0,  4'd0, 4'd0, 4'd0},
        '{4'd6, 4'd0, 4'd0,  4'd1, 4'd9, 4'd5,  4'd0, 4'd0, 4'd0},
        '{4'd0, 4'd9, 4'd8,  4'd0, 4'd0, 4'd0,  4'd0, 4'd6, 4'd0},

        '{4'd8, 4'd0, 4'd0,  4'd0, 4'd6, 4'd0,  4'd0, 4'd0, 4'd3},
        '{4'd4, 4'd0, 4'd0,  4'd8, 4'd0, 4'd3,  4'd0, 4'd0, 4'd1},
        '{4'd7, 4'd0, 4'd0,  4'd0, 4'd2, 4'd0,  4'd0, 4'd0, 4'd6},

        '{4'd0, 4'd6, 4'd0,  4'd0, 4'd0, 4'd0,  4'd2, 4'd8, 4'd0},
        '{4'd0, 4'd0, 4'd0,  4'd4, 4'd1, 4'd9,  4'd0, 4'd0, 4'd5},
        '{4'd0, 4'd0, 4'd0,  4'd0, 4'd8, 4'd0,  4'd0, 4'd7, 4'd9}
    };

    logic [3:0] board [9][9];
    logic       given [9][9];
    logic       by_solver [9][9];   // 1 = digit was placed by the solver (drawn yellow)
    logic [3:0] cur_r, cur_c;      // 0..8

    // ------------------------------------------------------------------
    // Hardware solver (keypad A)
    //
    // Backtracking search, one step per clock:
    //   FWD  : walk forward to the next non-clue cell (past the end = done)
    //   TRY  : put the smallest legal digit larger than the cell's current
    //          value there; if none fits, clear the cell and go BACK
    //   BACK : walk back to the previous non-clue cell, take its digit out
    //          of the used-masks, then TRY it again with a bigger digit
    //
    // row_used[r][k] = 1 means digit k+1 is already in row r (same for
    // columns and 3x3 boxes), so "is this digit legal?" is a few ANDs.
    // ------------------------------------------------------------------
    typedef enum logic [2:0] {S_IDLE, S_INIT, S_FWD, S_TRY, S_BACK} sstate_t;
    sstate_t    sstate;
    logic [3:0] sr, sc;                         // solver position
    logic [8:0] row_used [9], col_used [9], box_used [9];
    wire        solving = (sstate != S_IDLE);

    function automatic logic [3:0] box_of(input logic [3:0] r, input logic [3:0] c);
        return 4'((r / 3) * 3 + (c / 3));
    endfunction

    // masks for the clues alone (constants, worked out at build time)
    logic [8:0] init_row [9], init_col [9], init_box [9];
    always_comb begin
        for (int i = 0; i < 9; i++) begin
            init_row[i] = '0; init_col[i] = '0; init_box[i] = '0;
        end
        for (int r = 0; r < 9; r++)
            for (int c = 0; c < 9; c++)
                if (PUZZLE[r][c] != 4'd0) begin
                    init_row[r]               [PUZZLE[r][c] - 1] = 1'b1;
                    init_col[c]               [PUZZLE[r][c] - 1] = 1'b1;
                    init_box[(r/3)*3 + (c/3)] [PUZZLE[r][c] - 1] = 1'b1;
                end
    end

    // candidate digits for the solver's current cell: legal AND bigger
    // than what is already there (so backtracking tries the next one)
    logic [3:0] s_val, s_next;
    logic [3:0] s_box;
    logic [8:0] s_free;
    always_comb begin
        s_val  = board[sr][sc];
        s_box  = box_of(sr, sc);
        s_free = ~(row_used[sr] | col_used[sc] | box_used[s_box]) & (9'h1FF << s_val);
        s_next = 4'd0;                                  // 0 = nothing fits
        for (int k = 8; k >= 0; k--)                    // lowest bit wins
            if (s_free[k]) s_next = 4'(k + 1);
    end

    always_ff @(posedge CLK100MHZ) begin
        if (rst) begin
            for (int r = 0; r < 9; r++)
                for (int c = 0; c < 9; c++) begin
                    board[r][c] <= PUZZLE[r][c];
                    given[r][c] <= (PUZZLE[r][c] != 4'd0);
                    by_solver[r][c] <= 1'b0;
                end
            cur_r  <= 4'd0;
            cur_c  <= 4'd0;
            sstate <= S_IDLE;
        end else if (solving) begin
            // player input is ignored while the solver runs (a few ms at most)
            case (sstate)
                S_INIT: begin
                    // start from the clues: wipe player entries, load clue masks
                    for (int r = 0; r < 9; r++)
                        for (int c = 0; c < 9; c++)
                            begin
                            if (!given[r][c]) board[r][c] <= 4'd0;
                            by_solver[r][c] <= 1'b0;
                        end
                    for (int i = 0; i < 9; i++) begin
                        row_used[i] <= init_row[i];
                        col_used[i] <= init_col[i];
                        box_used[i] <= init_box[i];
                    end
                    sr <= 4'd0; sc <= 4'd0;
                    sstate <= S_FWD;
                end

                S_FWD: begin
                    if (!given[sr][sc])
                        sstate <= S_TRY;                // empty cell: fill it
                    else if (sr == 4'd8 && sc == 4'd8)
                        sstate <= S_IDLE;               // walked off the end: solved
                    else if (sc == 4'd8) begin sr <= sr + 4'd1; sc <= 4'd0; end
                    else                       sc <= sc + 4'd1;
                end

                S_TRY: begin
                    if (s_next != 4'd0) begin
                        // place the digit and mark it used
                        board[sr][sc]               <= s_next;
                        by_solver[sr][sc]           <= 1'b1;
                        row_used[sr] [s_next - 1]   <= 1'b1;
                        col_used[sc] [s_next - 1]   <= 1'b1;
                        box_used[s_box][s_next - 1] <= 1'b1;
                        if (sr == 4'd8 && sc == 4'd8)
                            sstate <= S_IDLE;           // last cell filled: solved
                        else begin
                            if (sc == 4'd8) begin sr <= sr + 4'd1; sc <= 4'd0; end
                            else                       sc <= sc + 4'd1;
                            sstate <= S_FWD;
                        end
                    end else begin
                        // dead end: empty this cell and back up
                        board[sr][sc]     <= 4'd0;
                        by_solver[sr][sc] <= 1'b0;
                        if (sr == 4'd0 && sc == 4'd0)
                            sstate <= S_IDLE;           // no solution exists
                        else begin
                            if (sc == 4'd0) begin sr <= sr - 4'd1; sc <= 4'd8; end
                            else                       sc <= sc - 4'd1;
                            sstate <= S_BACK;
                        end
                    end
                end

                S_BACK: begin
                    if (!given[sr][sc]) begin
                        // un-use this cell's digit, then try a bigger one
                        row_used[sr]   [s_val - 1] <= 1'b0;
                        col_used[sc]   [s_val - 1] <= 1'b0;
                        box_used[s_box][s_val - 1] <= 1'b0;
                        sstate <= S_TRY;
                    end else if (sr == 4'd0 && sc == 4'd0)
                        sstate <= S_IDLE;               // no solution exists
                    else if (sc == 4'd0) begin sr <= sr - 4'd1; sc <= 4'd8; end
                    else                       sc <= sc - 4'd1;
                end

                default: sstate <= S_IDLE;
            endcase
        end else begin
            // keypad A: start the solver
            if (key_pulse && key_val == 4'hA)
                sstate <= S_INIT;

            // cursor movement with wrap-around at 0 and 8
            if (p_u) cur_r <= (cur_r == 4'd0) ? 4'd8 : cur_r - 4'd1;
            if (p_d) cur_r <= (cur_r == 4'd8) ? 4'd0 : cur_r + 4'd1;
            if (p_l) cur_c <= (cur_c == 4'd0) ? 4'd8 : cur_c - 4'd1;
            if (p_r) cur_c <= (cur_c == 4'd8) ? 4'd0 : cur_c + 4'd1;

            // keypad: 1-9 writes the digit, 0 clears (clues are locked)
            if (key_pulse && key_val <= 4'd9 && !given[cur_r][cur_c])
            begin
                board[cur_r][cur_c]     <= key_val;
                by_solver[cur_r][cur_c] <= 1'b0;   // player overwrite -> cyan again
            end

            // BTNC: wipe every player entry, keep the clues
            if (p_c)
                for (int r = 0; r < 9; r++)
                    for (int c = 0; c < 9; c++)
                        begin
                            if (!given[r][c]) board[r][c] <= 4'd0;
                            by_solver[r][c] <= 1'b0;
                        end
        end
    end

    // ------------------------------------------------------------------
    // Rule checking (loop bounds are constants, so synthesis only builds
    // comparators for the 20 "peer" cells of each cell)
    // ------------------------------------------------------------------
    logic conflict [9][9];
    logic any_conflict, all_filled, solved;

    always_comb begin
        any_conflict = 1'b0;
        all_filled   = 1'b1;
        for (int r = 0; r < 9; r++) begin
            for (int c = 0; c < 9; c++) begin
                conflict[r][c] = 1'b0;
                if (board[r][c] == 4'd0) all_filled = 1'b0;
                for (int r2 = 0; r2 < 9; r2++) begin
                    for (int c2 = 0; c2 < 9; c2++) begin
                        if (!(r == r2 && c == c2) &&
                            (r == r2 || c == c2 || ((r / 3) == (r2 / 3) && (c / 3) == (c2 / 3)))) begin
                            if (board[r][c] != 4'd0 && board[r][c] == board[r2][c2])
                                conflict[r][c] = 1'b1;
                        end
                    end
                end
                any_conflict = any_conflict | conflict[r][c];
            end
        end
        solved = all_filled && !any_conflict;
    end

    assign LED = {16{solved}};

    // ------------------------------------------------------------------
    // Rendering: 450x450 grid, 50x50 cells, at (95, 15)
    // ------------------------------------------------------------------
    localparam int GX   = 95;
    localparam int GY   = 15;
    localparam int CELL_PX = 50;
    localparam int GSZ  = 9 * CELL_PX;   // 450

    // 5x7 font, row 0 in the MSBs, leftmost pixel = MSB of each 5-bit row
    function automatic logic [4:0] font_row(input logic [3:0] d, input logic [2:0] r);
        logic [34:0] f;
        case (d)
            4'd1:    f = 35'b00100_01100_00100_00100_00100_00100_01110;
            4'd2:    f = 35'b01110_10001_00001_00010_00100_01000_11111;
            4'd3:    f = 35'b11110_00001_00001_01110_00001_00001_11110;
            4'd4:    f = 35'b00010_00110_01010_10010_11111_00010_00010;
            4'd5:    f = 35'b11111_10000_11110_00001_00001_10001_01110;
            4'd6:    f = 35'b00110_01000_10000_11110_10001_10001_01110;
            4'd7:    f = 35'b11111_00001_00010_00100_01000_01000_01000;
            4'd8:    f = 35'b01110_10001_10001_01110_10001_10001_01110;
            4'd9:    f = 35'b01110_10001_10001_01111_00001_00010_01100;
            default: f = '0;
        endcase
        return f[34 - 5*r -: 5];
    endfunction

    logic [9:0]  gx, gy;
    logic        in_grid;
    logic [3:0]  col, row;
    logic [5:0]  lx, ly;          // 0..49 inside a cell
    logic [3:0]  val;
    logic        thick, thin, in_digit, digit_px;
    logic [4:0]  dx, dy;
    logic [4:0]  frow;
    logic [11:0] color;

    always_comb begin
        gx      = hc - 10'(GX);
        gy      = vc - 10'(GY);
        in_grid = (hc >= GX) && (hc < GX + GSZ) && (vc >= GY) && (vc < GY + GSZ);

        // which column / row, and position inside that cell
        col = 4'd0;  lx = 6'(gx);
        row = 4'd0;  ly = 6'(gy);
        for (int k = 1; k < 9; k++) begin
            if (gx >= 10'(k * CELL_PX)) begin col = 4'(k); lx = 6'(gx - 10'(k * CELL_PX)); end
            if (gy >= 10'(k * CELL_PX)) begin row = 4'(k); ly = 6'(gy - 10'(k * CELL_PX)); end
        end

        val = board[row][col];

        // thick lines around 3x3 boxes and the outside, thin lines between cells
        thick = (gx < 2) || (gx >= GSZ - 2) || (gx >= 149 && gx < 152) || (gx >= 299 && gx < 302) ||
                (gy < 2) || (gy >= GSZ - 2) || (gy >= 149 && gy < 152) || (gy >= 299 && gy < 302);
        thin  = (lx == 0) || (lx == CELL_PX - 1) || (ly == 0) || (ly == CELL_PX - 1);

        // digit = 5x7 font scaled 4x -> 20x28 px, centred in the 50x50 cell
        in_digit = (lx >= 15) && (lx < 35) && (ly >= 11) && (ly < 39);
        dx       = 5'(lx - 6'd15);
        dy       = 5'(ly - 6'd11);
        frow     = font_row(val, dy[4:2]);
        digit_px = in_digit && (val != 4'd0) && frow[3'd4 - dx[4:2]];

        // colour priority (later wins)
        color = 12'h000;
        if (active) begin
            color = solved ? 12'h0A2 : 12'h000;
            if (in_grid) begin
                color = (row == cur_r && col == cur_c) ? 12'h357 : 12'h112;
                if (digit_px)
                    color = conflict[row][col] ? 12'hF33 :
                            given[row][col]     ? 12'hFFF :
                            by_solver[row][col] ? 12'hFE0 : 12'h4DF;
                if (thin)  color = 12'h555;
                if (thick) color = 12'hFFF;
            end
        end
    end

    // register outputs (keeps colour aligned with sync)
    always_ff @(posedge CLK100MHZ) begin
        if (pix_en) begin
            {VGA_R, VGA_G, VGA_B} <= color;
            VGA_HS <= hs;
            VGA_VS <= vs;
        end
    end

endmodule


// ============================================================================
// 640x480 @ 60 Hz VGA timing (25 MHz pixel rate via clock enable)
// ============================================================================
module vga_640x480 (
    input  logic       clk, rst, pix_en,
    output logic [9:0] hc, vc,
    output logic       hsync, vsync, active
);
    localparam int H_VIS = 640, H_FP = 16, H_SYNC = 96, H_BP = 48;
    localparam int V_VIS = 480, V_FP = 10, V_SYNC = 2,  V_BP = 33;
    localparam int H_TOT = H_VIS + H_FP + H_SYNC + H_BP;   // 800
    localparam int V_TOT = V_VIS + V_FP + V_SYNC + V_BP;   // 525

    always_ff @(posedge clk) begin
        if (rst) begin
            hc <= '0;
            vc <= '0;
        end else if (pix_en) begin
            if (hc == H_TOT - 1) begin
                hc <= '0;
                vc <= (vc == V_TOT - 1) ? '0 : vc + 10'd1;
            end else begin
                hc <= hc + 10'd1;
            end
        end
    end

    assign hsync  = ~((hc >= H_VIS + H_FP) && (hc < H_VIS + H_FP + H_SYNC)); // active low
    assign vsync  = ~((vc >= V_VIS + V_FP) && (vc < V_VIS + V_FP + V_SYNC)); // active low
    assign active = (hc < H_VIS) && (vc < V_VIS);
endmodule


// ============================================================================
// Pmod KYPD scanner
//   Drives one column low at a time (~1.3 ms each), reads the 4 rows
//   (a pressed key pulls its row low). After a full 4-column scan (~5 ms)
//   the 16-key snapshot is compared to the previous one; a key counts only
//   when two scans in a row agree (debounce), and a pulse is sent only when
//   going from "no key held" to "a key held" (one entry per press).
//
//   Keypad layout          col index: COL1 COL2 COL3 COL4
//     1 2 3 A    ROW1
//     4 5 6 B    ROW2
//     7 8 9 C    ROW3
//     0 F E D    ROW4
// ============================================================================
module kypd_scan (
    input  logic       clk,
    input  logic [3:0] row,
    output logic [3:0] col,
    output logic       key_pulse,
    output logic [3:0] key_val
);
    // key index = col*4 + row  ->  printed key value
    localparam logic [3:0] KEYMAP [16] = '{
        4'h1, 4'h4, 4'h7, 4'h0,     // COL1, ROW1..ROW4
        4'h2, 4'h5, 4'h8, 4'hF,     // COL2
        4'h3, 4'h6, 4'h9, 4'hE,     // COL3
        4'hA, 4'hB, 4'hC, 4'hD      // COL4
    };

    logic [16:0] tick     = '0;       // ~1.3 ms per column at 100 MHz
    logic [1:0]  col_sel  = '0;
    logic [3:0]  row_s1   = 4'hF, row_s2 = 4'hF;
    logic [15:0] scan     = '0;       // keys seen during the current scan
    logic [15:0] prev     = '0;       // previous full scan
    logic [15:0] held     = '0;       // debounced key state

    assign col = ~(4'b0001 << col_sel);   // active-low: selected column = 0

    // complete snapshot at the end of a scan: COL1-3 from earlier, COL4 live
    wire [15:0] snap = {~row_s2, scan[11:0]};

    always_ff @(posedge clk) begin
        row_s1    <= row;                 // synchronize async inputs
        row_s2    <= row_s1;
        key_pulse <= 1'b0;
        tick      <= tick + 17'd1;

        if (&tick) begin
            // sample at the end of the slot so the column has settled
            scan[col_sel*4 +: 4] <= ~row_s2;   // pressed = 1

            if (col_sel == 2'd3) begin
                // full scan finished (snap includes the column just sampled)
                if (snap == prev) begin            // stable for two scans
                    if (held == 16'd0 && snap != 16'd0) begin
                        for (int i = 15; i >= 0; i--)   // lowest index wins
                            if (snap[i]) key_val <= KEYMAP[i];
                        key_pulse <= 1'b1;
                    end
                    held <= snap;
                end
                prev <= snap;
            end
            col_sel <= col_sel + 2'd1;
        end
    end
endmodule


// ============================================================================
// Button debouncer: ~10 ms stable time at 100 MHz, one-cycle pulse on press
// ============================================================================
module debounce #(parameter int N = 20) (
    input  logic clk,
    input  logic btn,
    output logic pulse
);
    logic [1:0]   sync  = '0;
    logic [N-1:0] cnt   = '0;
    logic         state = 1'b0;

    always_ff @(posedge clk) begin
        sync  <= {sync[0], btn};
        pulse <= 1'b0;
        if (sync[1] != state) begin
            cnt <= cnt + 1'b1;
            if (&cnt) begin
                state <= sync[1];
                pulse <= sync[1];      // pulse only on press, not release
                cnt   <= '0;
            end
        end else begin
            cnt <= '0;
        end
    end
endmodule