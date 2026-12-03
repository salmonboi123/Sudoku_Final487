// ============================================================================
// 9x9 Sudoku on VGA (640x480 @ 60 Hz) for Digilent Nexys A7-100T
//
// Controls
//   BTNU / BTND / BTNL / BTNR : move cursor (wraps at edges)
//   Pmod KYPD on JA (top row) : 1-9 writes that digit into the cursor cell,
//                               0 clears the cell,
//                               A solves the board in hardware, B-F ignored
//   BTNC                      : clear all of the player's entries (clues stay)
//   SW0                       : solver slow mode (watch it fill in / backtrack)
//   CPU_RESETN (red button)   : reset entire board (puzzle reloaded, cursor home)
//
// Solver (keypad A)
//   Pass 1 keeps the player's entries and solves around them.
//   If that is impossible, pass 2 clears the player's entries and solves
//   from the clues only.
//
// Display
//   450x450 grid (50x50 px cells) centred on screen
//   White digits  = given clues (cannot be changed)
//   Cyan digits   = your entries
//   Yellow digits = filled in by the solver (keypad A)
//   Red digits    = conflict in row / column / 3x3 box
//   Green screen border + all LEDs on = solved
//   LED15 = solver running, LED14 = no solution,
//   LED13 = solver had to clear your entries
// ============================================================================

module sudoku_top (
    input  logic        CLK100MHZ,
    input  logic        CPU_RESETN,
    input  logic        BTNC, BTNU, BTND, BTNL, BTNR,
    input  logic [0:0]  SW,           // SW[0] = solver slow mode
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
    // Hardware solver (keypad A): backtracking Moore FSM, two passes
    //
    //   Pass 1: clues AND the player's entries are locked. If the board can
    //           be solved around them, the player's numbers are kept.
    //   Pass 2: only if pass 1 fails (or the player's entries break a rule).
    //           Player entries are cleared and the board is solved from the
    //           clues alone.
    //
    //   row_used[r][k] = 1 means digit k+1 is already in row r (same for
    //   columns and 3x3 boxes), so the legal digits for a cell are
    //   ~(row | col | box). A priority encoder picks the lowest legal digit
    //   above the cell's current value.
    //
    //   States
    //     IDLE    : wait for keypad A
    //     INIT    : load locked cells into the masks, flag any duplicate
    //     CHK_F   : at end -> DONE, locked cell -> SKIP_F, else -> PICK
    //     SKIP_F  : step forward
    //     PICK    : legal digit found -> PLACE, else -> CLEAR
    //     PLACE   : write digit, set mask bits, step forward
    //     CLEAR   : write 0, step back
    //     CHK_B   : before start -> RETRY (pass 1) or FAIL (pass 2),
    //               locked cell -> SKIP_B, else -> RELEASE
    //     SKIP_B  : step back
    //     RELEASE : clear this cell's mask bits (keep its digit) -> PICK
    //     RETRY   : clear player entries, unlock them, start pass 2
    //     DONE / FAIL
    //
    //   SW0 = slow mode: the FSM takes one step every ~10 ms.
    // ------------------------------------------------------------------
    logic [19:0] slow_cnt = '0;
    always_ff @(posedge CLK100MHZ) slow_cnt <= slow_cnt + 20'd1;
    wire step_en = SW[0] ? (slow_cnt == '0) : 1'b1;

    typedef enum logic [3:0] {
        S_IDLE, S_INIT, S_CHK_F, S_SKIP_F, S_PICK, S_PLACE,
        S_CLEAR, S_CHK_B, S_SKIP_B, S_RELEASE, S_RETRY, S_DONE, S_FAIL
    } sstate_t;

    sstate_t    sstate;
    logic [3:0] sr, sc;                         // solver position
    logic [8:0] row_used [9], col_used [9], box_used [9];
    logic       locked [9][9];                  // cells the solver may not change
    logic       at_end, past_start;             // walked off either end
    logic       pass2;                          // 1 = player entries were wiped
    logic       dup_seen;                       // a locked cell broke a rule
    wire        solving = (sstate != S_IDLE) && (sstate != S_DONE) && (sstate != S_FAIL);

    // which 3x3 box a cell is in (0..8)
    function automatic logic [3:0] box_of(input logic [3:0] r, input logic [3:0] c);
        logic [3:0] br, bc;
        br = (r < 4'd3) ? 4'd0 : (r < 4'd6) ? 4'd1 : 4'd2;
        bc = (c < 4'd3) ? 4'd0 : (c < 4'd6) ? 4'd1 : 4'd2;
        return br * 4'd3 + bc;
    endfunction

    // one-hot mask bit for a digit 1..9 (0 -> no bit)
    function automatic logic [8:0] bit_of(input logic [3:0] n);
        return (n == 4'd0) ? 9'd0 : (9'd1 << (n - 4'd1));
    endfunction

    // step forward / back through the cells; MSB flags running off the edge
    function automatic logic [8:0] step_fwd(input logic [3:0] r, input logic [3:0] c);
        if (r == 4'd8 && c == 4'd8) return {1'b1, r, c};
        else if (c == 4'd8)         return {1'b0, r + 4'd1, 4'd0};
        else                        return {1'b0, r, c + 4'd1};
    endfunction

    function automatic logic [8:0] step_back(input logic [3:0] r, input logic [3:0] c);
        if (r == 4'd0 && c == 4'd0) return {1'b1, r, c};
        else if (c == 4'd0)         return {1'b0, r - 4'd1, 4'd8};
        else                        return {1'b0, r, c - 4'd1};
    endfunction

    // datapath: lowest legal digit above the current cell's value
    logic [3:0] s_val, s_box, s_next;
    logic [8:0] s_used, s_free;
    logic       s_found, s_dup;
    always_comb begin
        s_val   = board[sr][sc];
        s_box   = box_of(sr, sc);
        s_used  = row_used[sr] | col_used[sc] | box_used[s_box];
        s_free  = ~s_used & (9'h1FF << s_val);           // only digits > s_val
        s_found = |s_free;
        s_dup   = locked[sr][sc] && |(s_used & bit_of(s_val));   // INIT rule check
        s_next  = 4'd0;
        for (int k = 8; k >= 0; k--)                     // lowest bit wins
            if (s_free[k]) s_next = 4'(k + 1);
    end

    always_ff @(posedge CLK100MHZ) begin
        if (rst) begin
            for (int r = 0; r < 9; r++)
                for (int c = 0; c < 9; c++) begin
                    board[r][c]     <= PUZZLE[r][c];
                    given[r][c]     <= (PUZZLE[r][c] != 4'd0);
                    by_solver[r][c] <= 1'b0;
                    locked[r][c]    <= 1'b0;
                end
            for (int i = 0; i < 9; i++) begin
                row_used[i] <= '0;
                col_used[i] <= '0;
                box_used[i] <= '0;
            end
            cur_r      <= 4'd0;
            cur_c      <= 4'd0;
            sstate     <= S_IDLE;
            sr         <= 4'd0;
            sc         <= 4'd0;
            at_end     <= 1'b0;
            past_start <= 1'b0;
            pass2      <= 1'b0;
            dup_seen   <= 1'b0;
        end else begin
            // cursor movement with wrap-around at 0 and 8 (allowed while solving)
            if (p_u) cur_r <= (cur_r == 4'd0) ? 4'd8 : cur_r - 4'd1;
            if (p_d) cur_r <= (cur_r == 4'd8) ? 4'd0 : cur_r + 4'd1;
            if (p_l) cur_c <= (cur_c == 4'd0) ? 4'd8 : cur_c - 4'd1;
            if (p_r) cur_c <= (cur_c == 4'd8) ? 4'd0 : cur_c + 4'd1;

            if (!solving) begin
                if (key_pulse && key_val == 4'hA) begin
                    // keypad A: start pass 1, lock the clues and the player's entries
                    sstate     <= S_INIT;
                    sr         <= 4'd0;
                    sc         <= 4'd0;
                    at_end     <= 1'b0;
                    past_start <= 1'b0;
                    pass2      <= 1'b0;
                    dup_seen   <= 1'b0;
                    for (int i = 0; i < 9; i++) begin
                        row_used[i] <= '0;
                        col_used[i] <= '0;
                        box_used[i] <= '0;
                    end
                    for (int r = 0; r < 9; r++)
                        for (int c = 0; c < 9; c++)
                            locked[r][c] <= given[r][c] || (board[r][c] != 4'd0);
                end

                // keypad: 1-9 writes the digit, 0 clears (clues are locked)
                if (key_pulse && key_val <= 4'd9 && !given[cur_r][cur_c]) begin
                    board[cur_r][cur_c]     <= key_val;
                    by_solver[cur_r][cur_c] <= 1'b0;   // player overwrite -> cyan again
                end

                // BTNC: wipe every player entry, keep the clues
                if (p_c)
                    for (int r = 0; r < 9; r++)
                        for (int c = 0; c < 9; c++) begin
                            if (!given[r][c]) board[r][c] <= 4'd0;
                            by_solver[r][c] <= 1'b0;
                        end
            end else if (step_en) begin
                // solver owns the board while it runs; player input is ignored
                case (sstate)
                    S_INIT: begin
                        if (locked[sr][sc]) begin
                            row_used[sr]    <= row_used[sr]    | bit_of(s_val);
                            col_used[sc]    <= col_used[sc]    | bit_of(s_val);
                            box_used[s_box] <= box_used[s_box] | bit_of(s_val);
                            if (s_dup) dup_seen <= 1'b1;
                        end
                        if (sr == 4'd8 && sc == 4'd8) begin
                            sr <= 4'd0;
                            sc <= 4'd0;
                            if (dup_seen || s_dup)
                                sstate <= pass2 ? S_FAIL : S_RETRY;   // locked cells break a rule
                            else
                                sstate <= S_CHK_F;
                        end else begin
                            {at_end, sr, sc} <= step_fwd(sr, sc);
                        end
                    end

                    S_CHK_F: begin
                        if (at_end)              sstate <= S_DONE;
                        else if (locked[sr][sc]) sstate <= S_SKIP_F;
                        else                     sstate <= S_PICK;
                    end

                    S_SKIP_F: begin
                        {at_end, sr, sc} <= step_fwd(sr, sc);
                        sstate <= S_CHK_F;
                    end

                    S_PICK: sstate <= s_found ? S_PLACE : S_CLEAR;

                    S_PLACE: begin
                        board[sr][sc]     <= s_next;
                        by_solver[sr][sc] <= 1'b1;
                        row_used[sr]      <= row_used[sr]    | bit_of(s_next);
                        col_used[sc]      <= col_used[sc]    | bit_of(s_next);
                        box_used[s_box]   <= box_used[s_box] | bit_of(s_next);
                        {at_end, sr, sc}  <= step_fwd(sr, sc);
                        sstate <= S_CHK_F;
                    end

                    S_CLEAR: begin
                        board[sr][sc]        <= 4'd0;
                        by_solver[sr][sc]    <= 1'b0;
                        {past_start, sr, sc} <= step_back(sr, sc);
                        sstate <= S_CHK_B;
                    end

                    S_CHK_B: begin
                        if (past_start)          sstate <= pass2 ? S_FAIL : S_RETRY;
                        else if (locked[sr][sc]) sstate <= S_SKIP_B;
                        else                     sstate <= S_RELEASE;
                    end

                    S_SKIP_B: begin
                        {past_start, sr, sc} <= step_back(sr, sc);
                        sstate <= S_CHK_B;
                    end

                    S_RELEASE: begin
                        row_used[sr]    <= row_used[sr]    & ~bit_of(s_val);
                        col_used[sc]    <= col_used[sc]    & ~bit_of(s_val);
                        box_used[s_box] <= box_used[s_box] & ~bit_of(s_val);
                        sstate <= S_PICK;
                    end

                    S_RETRY: begin
                        // pass 2: wipe the player's entries, only clues stay locked
                        for (int r = 0; r < 9; r++)
                            for (int c = 0; c < 9; c++) begin
                                if (!given[r][c]) board[r][c] <= 4'd0;
                                by_solver[r][c] <= 1'b0;
                                locked[r][c]    <= given[r][c];
                            end
                        for (int i = 0; i < 9; i++) begin
                            row_used[i] <= '0;
                            col_used[i] <= '0;
                            box_used[i] <= '0;
                        end
                        sr         <= 4'd0;
                        sc         <= 4'd0;
                        at_end     <= 1'b0;
                        past_start <= 1'b0;
                        pass2      <= 1'b1;
                        dup_seen   <= 1'b0;
                        sstate     <= S_INIT;
                    end

                    default: sstate <= S_IDLE;
                endcase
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

    assign LED = solved ? 16'hFFFF : {solving, (sstate == S_FAIL), pass2, 13'd0};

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
