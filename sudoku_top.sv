module sudoku (
    input  logic        clk_100MHz,    // system clock (100 MHz)

    input  logic        bt_clr_n,      // CPU RESET (active low): clear player entries / abort solver
    input  logic        bt_del,        // BTNC: delete the digit in the cursor cell
    input  logic        bt_up,         // BTNU: cursor up
    input  logic        bt_down,       // BTND: cursor down
    input  logic        bt_left,       // BTNL: cursor left
    input  logic        bt_right,      // BTNR: cursor right

    input  logic        sw_slow,       // SW0: solver slow mode (watch it work)

    output logic [4:1]  KB_col,        // keypad column pins
    input  logic [4:1]  KB_row,        // keypad row pins

    output logic [3:0]  VGA_red,       // VGA colour outputs
    output logic [3:0]  VGA_green,
    output logic [3:0]  VGA_blue,
    output logic        VGA_hsync,     // VGA sync outputs (active low)
    output logic        VGA_vsync,

    output logic [15:0] LED            // all on when solved, else solver status
);

    //------------------------------------------------------------------
    // Controls
    //   BTNU / BTND / BTNL / BTNR : move cursor (wraps at edges)
    //   Keypad 1-9                : write that digit into the cursor cell
    //   Keypad 0                  : clear the cursor cell
    //   Keypad A                  : solver completes the board (if a player
    //                               digit is wrong it wipes them and retries)
    //   SW0                       : solver slow mode (one step every ~10 ms)
    //   Keypad B                  : new random puzzle
    //   BTNC                      : delete the digit in the cursor cell
    //   CPU RESET                 : clear all player entries (aborts a solve)
    //
    // Display
    //   White = clue, cyan = player, yellow = solver, red = conflict
    //   Green border + all LEDs on = solved
    //   Red border = solver found no answer from the current board
    //   LED15 = solver running, LED14 = no answer,
    //   LED13 = solver had to clear your entries
    //------------------------------------------------------------------

    logic [15:0] cnt = '0;             // counter to generate timing signals

    logic kp_clk;                      // keypad interrogation clock
    logic pix_en;                      // 25 MHz pixel enable

    logic [3:0] por_cnt  = '0;         // power-on reset counter
    logic [1:0] rst_sync = 2'b11;
    logic rst;                         // synchronous reset (power-on only)

    logic p_clr;                       // CPU RESET pulse: clear all entries
    logic p_del;                       // BTNC pulse: delete cursor cell
    logic p_up, p_down, p_left, p_right;   // cursor button pulses

    logic       kp_hit;                // key held (keypad clock domain)
    logic [3:0] kp_value;              // key value (keypad clock domain)
    logic [2:0] hit_sync;              // kp_hit moved into the 100 MHz domain
    logic [3:0] val_s1, val_s2;        // kp_value moved into the 100 MHz domain
    logic       key_new;               // one-clock pulse on each key press
    logic [3:0] key_val;               // value of that key

    logic [3:0] board     [9][9];      // digit in each cell, 0 = blank
    logic       given     [9][9];      // 1 = clue (locked)
    logic       by_solver [9][9];      // 1 = placed by the solver (yellow)
    logic [3:0] cur_r, cur_c;          // cursor position, 0..8

    logic [3:0] gen_puzzle [9][9];     // new puzzle from the generator
    logic       gen_done;              // one-clock pulse: puzzle ready
    logic       gen_busy;              // 1 = waiting for the generator
    logic       new_game;              // one-clock pulse: keypad B
    logic       gen_rst;               // restarts the generator

    logic       conflict [9][9];       // 1 = cell clashes with a peer
    logic       any_conflict;
    logic       solved;

    logic       slv_start, slv_abort;  // solver controls
    logic       slv_busy, slv_fail;
    logic       slv_pass2;             // solver cleared the player's entries
    logic       slv_rst;               // power-on or new game
    logic       slv_wr_en;             // solver write port
    logic       slv_wipe;              // solver: clear every non-clue cell
    logic [3:0] slv_wr_r, slv_wr_c, slv_wr_val;
    logic       slv_fixed [9][9];      // cells the solver must not change
    logic       solve_fail;            // 1 = show red border

    logic [9:0]  hc, vc;               // VGA pixel position
    logic        hs, vs, active;
    logic [11:0] color;                // colour of the current pixel

    //------------------------------------------------------------------
    // Counter / timing generation
    //------------------------------------------------------------------

    always_ff @(posedge clk_100MHz) begin
        cnt <= cnt + 16'd1;            // increment counter
    end

    assign kp_clk = cnt[15];           // keypad interrogation clock (~1.5 kHz)
    assign pix_en = (cnt[1:0] == 2'b00); // 100 MHz / 4 = 25 MHz pixel rate

    //------------------------------------------------------------------
    // Reset: held for 16 clocks at power-on only. (The CPU RESET button
    // is now an ordinary button, see below.)
    //------------------------------------------------------------------

    always_ff @(posedge clk_100MHz) begin
        if (por_cnt != 4'hF) por_cnt <= por_cnt + 4'd1;
        rst_sync <= {rst_sync[0], (por_cnt != 4'hF)};
    end

    assign rst = rst_sync[1];

    //------------------------------------------------------------------
    // Buttons
    //------------------------------------------------------------------

    debounce db_clr   (.clk(clk_100MHz), .btn(~bt_clr_n), .pulse(p_clr));  // active low
    debounce db_del   (.clk(clk_100MHz), .btn(bt_del),    .pulse(p_del));
    debounce db_up    (.clk(clk_100MHz), .btn(bt_up),    .pulse(p_up));
    debounce db_down  (.clk(clk_100MHz), .btn(bt_down),  .pulse(p_down));
    debounce db_left  (.clk(clk_100MHz), .btn(bt_left),  .pulse(p_left));
    debounce db_right (.clk(clk_100MHz), .btn(bt_right), .pulse(p_right));

    //------------------------------------------------------------------
    // Keypad interface
    //------------------------------------------------------------------

    keypad kp1 (
        .samp_ck (kp_clk),
        .col     (KB_col),
        .row     (KB_row),
        .value   (kp_value),
        .hit     (kp_hit)
    );

    // bring hit/value into the 100 MHz domain and pulse once per press
    always_ff @(posedge clk_100MHz) begin
        hit_sync <= {hit_sync[1:0], kp_hit};
        val_s1   <= kp_value;
        val_s2   <= val_s1;
    end

    assign key_new = hit_sync[1] & ~hit_sync[2];
    assign key_val = val_s2;

    //------------------------------------------------------------------
    // Random puzzle generator
    //------------------------------------------------------------------

    // keypad B asks for a new board (not while the solver is running)
    assign new_game = !gen_busy && !slv_busy && key_new && (key_val == 4'hB);
    assign gen_rst  = rst || new_game;

    puzzle_generator gen1 (
        .clk    (clk_100MHz),
        .rst    (gen_rst),
        .done   (gen_done),
        .puzzle (gen_puzzle)
    );

    //------------------------------------------------------------------
    // Rule checker
    //------------------------------------------------------------------

    rule_check chk1 (
        .board        (board),
        .conflict     (conflict),
        .any_conflict (any_conflict),
        .solved       (solved)
    );

    assign LED = solved ? 16'hFFFF : {slv_busy, solve_fail, slv_pass2, 13'd0};

    //------------------------------------------------------------------
    // Solver
    //------------------------------------------------------------------

    assign slv_start = !gen_busy && !slv_busy && key_new && (key_val == 4'hA);
    assign slv_abort = slv_busy && p_clr;
    assign slv_rst   = rst || new_game;

    solver slv1 (
        .clk    (clk_100MHz),
        .rst    (slv_rst),
        .start  (slv_start),
        .abort  (slv_abort),
        .slow   (sw_slow),
        .board  (board),
        .given  (given),
        .busy   (slv_busy),
        .fail   (slv_fail),
        .pass2  (slv_pass2),
        .wr_en  (slv_wr_en),
        .wr_r   (slv_wr_r),
        .wr_c   (slv_wr_c),
        .wr_val (slv_wr_val),
        .wipe   (slv_wipe),
        .fixed  (slv_fixed)
    );

    //------------------------------------------------------------------
    // Board: the only place board/given/by_solver are written.
    // Priority: reset / new game > new puzzle > solver > player
    //------------------------------------------------------------------

    always_ff @(posedge clk_100MHz) begin
        if (rst || new_game) begin
            // power-on or keypad B: blank the board, wait for a new puzzle
            for (int r = 0; r < 9; r++)
                for (int c = 0; c < 9; c++) begin
                    board[r][c]     <= 4'd0;
                    given[r][c]     <= 1'b0;
                    by_solver[r][c] <= 1'b0;
                end
            cur_r      <= 4'd0;
            cur_c      <= 4'd0;
            solve_fail <= 1'b0;
            gen_busy   <= 1'b1;
        end
        else if (gen_busy) begin
            // waiting for the generator (~20 us); input is ignored
            if (gen_done) begin
                for (int r = 0; r < 9; r++)
                    for (int c = 0; c < 9; c++) begin
                        board[r][c] <= gen_puzzle[r][c];
                        given[r][c] <= (gen_puzzle[r][c] != 4'd0);
                    end
                gen_busy <= 1'b0;
            end
        end
        else if (slv_busy) begin
            // the cursor can still move while the solver runs (handy in slow mode)
            if (p_up)    cur_r <= (cur_r == 4'd0) ? 4'd8 : cur_r - 4'd1;
            if (p_down)  cur_r <= (cur_r == 4'd8) ? 4'd0 : cur_r + 4'd1;
            if (p_left)  cur_c <= (cur_c == 4'd0) ? 4'd8 : cur_c - 4'd1;
            if (p_right) cur_c <= (cur_c == 4'd8) ? 4'd0 : cur_c + 4'd1;

            if (slv_abort) begin
                // CPU RESET: remove the solver's digits, back to the player's board
                for (int r = 0; r < 9; r++)
                    for (int c = 0; c < 9; c++)
                        if (!slv_fixed[r][c]) begin
                            board[r][c]     <= 4'd0;
                            by_solver[r][c] <= 1'b0;
                        end
            end
            else if (slv_wipe) begin
                // pass 2 starting: clear the player's entries
                for (int r = 0; r < 9; r++)
                    for (int c = 0; c < 9; c++) begin
                        if (!given[r][c]) board[r][c] <= 4'd0;
                        by_solver[r][c] <= 1'b0;
                    end
            end
            else if (slv_wr_en) begin
                board[slv_wr_r][slv_wr_c]     <= slv_wr_val;
                by_solver[slv_wr_r][slv_wr_c] <= (slv_wr_val != 4'd0);
            end
            if (slv_fail) solve_fail <= 1'b1;
        end
        else begin
            if (slv_fail) solve_fail <= 1'b1;   // conflict found at start

            // any edit or new solve clears the "no answer" warning
            if (p_clr || p_del || (key_new && (key_val <= 4'd9 || key_val == 4'hA)))
                solve_fail <= 1'b0;

            // cursor movement with wrap-around at 0 and 8
            if (p_up)    cur_r <= (cur_r == 4'd0) ? 4'd8 : cur_r - 4'd1;
            if (p_down)  cur_r <= (cur_r == 4'd8) ? 4'd0 : cur_r + 4'd1;
            if (p_left)  cur_c <= (cur_c == 4'd0) ? 4'd8 : cur_c - 4'd1;
            if (p_right) cur_c <= (cur_c == 4'd8) ? 4'd0 : cur_c + 4'd1;

            // keypad 1-9 writes the digit, 0 clears (clues are locked)
            if (key_new && key_val <= 4'd9 && !given[cur_r][cur_c]) begin
                board[cur_r][cur_c]     <= key_val;
                by_solver[cur_r][cur_c] <= 1'b0;
            end

            // BTNC: delete the digit under the cursor (not a clue)
            if (p_del && !given[cur_r][cur_c]) begin
                board[cur_r][cur_c]     <= 4'd0;
                by_solver[cur_r][cur_c] <= 1'b0;
            end

            // CPU RESET: wipe every player entry, keep the clues
            if (p_clr)
                for (int r = 0; r < 9; r++)
                    for (int c = 0; c < 9; c++) begin
                        if (!given[r][c]) board[r][c] <= 4'd0;
                        by_solver[r][c] <= 1'b0;
                    end
        end
    end

    //------------------------------------------------------------------
    // VGA display
    //------------------------------------------------------------------

    vga_sync sync1 (
        .clk    (clk_100MHz),
        .rst    (rst),
        .pix_en (pix_en),
        .hc     (hc),
        .vc     (vc),
        .hsync  (hs),
        .vsync  (vs),
        .active (active)
    );

    vga_draw draw1 (
        .hc         (hc),
        .vc         (vc),
        .active     (active),
        .board      (board),
        .given      (given),
        .by_solver  (by_solver),
        .conflict   (conflict),
        .cur_r      (cur_r),
        .cur_c      (cur_c),
        .solved     (solved),
        .solve_fail (solve_fail),
        .color      (color)
    );

    // register outputs so colour stays lined up with the sync pulses
    always_ff @(posedge clk_100MHz) begin
        if (pix_en) begin
            {VGA_red, VGA_green, VGA_blue} <= color;
            VGA_hsync <= hs;
            VGA_vsync <= vs;
        end
    end

endmodule
