module solver (
    input  logic       clk,            // system clock (100 MHz)
    input  logic       rst,

    input  logic       start,          // pulse: begin solving
    input  logic       abort,          // pulse: stop now (top restores the board)

    input  logic [3:0] board [9][9],   // current board, 0 = blank
    input  logic       given [9][9],   // 1 = clue (never changed)
    input  logic       any_conflict,   // from rule_check

    output logic       busy,           // 1 while solving
    output logic       fail,           // one-clock pulse: no answer exists

    output logic       wr_en,          // write request: board[wr_r][wr_c] <= wr_val
    output logic [3:0] wr_r,
    output logic [3:0] wr_c,
    output logic [3:0] wr_val,

    output logic       fixed [9][9]    // 1 = digit was there when solving started
);

    //------------------------------------------------------------------
    // Backtracking search, one step per clock, in up to two passes.
    //
    //   Pass 1: keep every digit on the board (clues AND player digits)
    //           and only fill the empty cells. If the player's digits are
    //           all right, they survive.
    //   Pass 2: if pass 1 finds no answer (a wrong player digit) or the
    //           board already clashes, CLEAR wipes every non-clue cell and
    //           the search runs again from the clues alone. The clues
    //           always have an answer, so this pass always completes.
    //
    //   INIT : latch fixed[][] and build the used-masks from the board;
    //          if the board already has a clash, go to CLEAR (pass 1)
    //   CLEAR: write 0 to every non-clue cell, one per clock (81 clocks)
    //   FWD  : walk forward to the next empty cell (past the end = done)
    //   TRY  : write the smallest legal digit bigger than the cell's
    //          current value; if none fits, clear the cell and go BACK
    //   BACK : walk back to the previous cell the solver filled, take its
    //          digit out of the masks, then TRY it with a bigger digit
    //
    // row_used[r][k] = 1 means digit k+1 is already in row r (same for
    // columns and 3x3 boxes), so "is this digit legal?" is a few ANDs.
    //------------------------------------------------------------------

    typedef enum logic [2:0] {
        S_IDLE,
        S_INIT,
        S_FWD,
        S_TRY,
        S_BACK,
        S_CLEAR
    } state_t;                         // state machine states

    state_t     state;
    logic       pass2;                 // 1 = solving from the clues alone
    logic [3:0] sr, sc;                // solver position
    logic [8:0] row_used [9];          // digits used in each row
    logic [8:0] col_used [9];          // digits used in each column
    logic [8:0] box_used [9];          // digits used in each 3x3 box

    logic [8:0] init_row [9], init_col [9], init_box [9];
    logic [3:0] s_val, s_next, s_box;
    logic [8:0] s_free;

    function automatic logic [3:0] box_of(input logic [3:0] r, input logic [3:0] c);
        return 4'((r / 3) * 3 + (c / 3));
    endfunction

    //------------------------------------------------------------------
    // Masks for every digit currently on the board
    //------------------------------------------------------------------
    always_comb begin
        for (int i = 0; i < 9; i++) begin
            init_row[i] = '0;
            init_col[i] = '0;
            init_box[i] = '0;
        end
        for (int r = 0; r < 9; r++)
            for (int c = 0; c < 9; c++)
                if (board[r][c] != 4'd0) begin
                    init_row[r]               [board[r][c] - 1] = 1'b1;
                    init_col[c]               [board[r][c] - 1] = 1'b1;
                    init_box[(r/3)*3 + (c/3)] [board[r][c] - 1] = 1'b1;
                end
    end

    //------------------------------------------------------------------
    // Next candidate for the current cell: legal AND bigger than the
    // digit already there (so backtracking moves on to the next one)
    //------------------------------------------------------------------
    always_comb begin
        s_val  = board[sr][sc];
        s_box  = box_of(sr, sc);
        s_free = ~(row_used[sr] | col_used[sc] | box_used[s_box]) & (9'h1FF << s_val);
        s_next = 4'd0;                         // 0 = nothing fits
        for (int k = 8; k >= 0; k--)           // lowest bit wins
            if (s_free[k]) s_next = 4'(k + 1);
    end

    //------------------------------------------------------------------
    // Outputs
    //------------------------------------------------------------------
    assign busy   = (state != S_IDLE);
    assign wr_en  = (state == S_TRY) ||                      // place or clear
                    (state == S_CLEAR && !given[sr][sc]);    // wipe player digit
    assign wr_r   = sr;
    assign wr_c   = sc;
    assign wr_val = (state == S_TRY) ? s_next : 4'd0;

    //------------------------------------------------------------------
    // State machine
    //------------------------------------------------------------------
    always_ff @(posedge clk) begin
        fail <= 1'b0;

        if (rst || abort) begin
            state <= S_IDLE;
            pass2 <= 1'b0;
        end
        else begin
            case (state)

                S_IDLE: begin
                    if (start) begin
                        pass2 <= 1'b0;
                        state <= S_INIT;
                    end
                end

                S_INIT: begin
                    for (int r = 0; r < 9; r++)
                        for (int c = 0; c < 9; c++)
                            fixed[r][c] <= (board[r][c] != 4'd0);
                    for (int i = 0; i < 9; i++) begin
                        row_used[i] <= init_row[i];
                        col_used[i] <= init_col[i];
                        box_used[i] <= init_box[i];
                    end
                    sr <= 4'd0;
                    sc <= 4'd0;
                    if (any_conflict) begin            // board already clashes
                        if (pass2) begin fail <= 1'b1; state <= S_IDLE; end
                        else begin pass2 <= 1'b1; state <= S_CLEAR; end
                    end
                    else state <= S_FWD;
                end

                S_FWD: begin
                    if (!fixed[sr][sc])
                        state <= S_TRY;                // empty cell: fill it
                    else if (sr == 4'd8 && sc == 4'd8)
                        state <= S_IDLE;               // walked off the end: solved
                    else if (sc == 4'd8) begin sr <= sr + 4'd1; sc <= 4'd0; end
                    else sc <= sc + 4'd1;
                end

                S_TRY: begin
                    if (s_next != 4'd0) begin
                        // digit placed (via wr_*): mark it used
                        row_used[sr]   [s_next - 1] <= 1'b1;
                        col_used[sc]   [s_next - 1] <= 1'b1;
                        box_used[s_box][s_next - 1] <= 1'b1;
                        if (sr == 4'd8 && sc == 4'd8)
                            state <= S_IDLE;           // last cell filled: solved
                        else begin
                            if (sc == 4'd8) begin sr <= sr + 4'd1; sc <= 4'd0; end
                            else sc <= sc + 4'd1;
                            state <= S_FWD;
                        end
                    end
                    else begin
                        // dead end: cell cleared (via wr_*), back up
                        if (sr == 4'd0 && sc == 4'd0) begin
                            // no answer with these digits
                            if (pass2) begin fail <= 1'b1; state <= S_IDLE; end
                            else begin pass2 <= 1'b1; state <= S_CLEAR; end
                        end
                        else begin
                            if (sc == 4'd0) begin sr <= sr - 4'd1; sc <= 4'd8; end
                            else sc <= sc - 4'd1;
                            state <= S_BACK;
                        end
                    end
                end

                S_BACK: begin
                    if (!fixed[sr][sc]) begin
                        // un-use this cell's digit, then try a bigger one
                        row_used[sr]   [s_val - 1] <= 1'b0;
                        col_used[sc]   [s_val - 1] <= 1'b0;
                        box_used[s_box][s_val - 1] <= 1'b0;
                        state <= S_TRY;
                    end
                    else if (sr == 4'd0 && sc == 4'd0) begin
                        // no answer with these digits
                        if (pass2) begin fail <= 1'b1; state <= S_IDLE; end
                        else begin pass2 <= 1'b1; state <= S_CLEAR; end
                    end
                    else if (sc == 4'd0) begin sr <= sr - 4'd1; sc <= 4'd8; end
                    else sc <= sc - 4'd1;
                end

                S_CLEAR: begin
                    // wipe one non-clue cell per clock (via wr_*), then retry
                    if (sr == 4'd8 && sc == 4'd8) begin
                        sr <= 4'd0;
                        sc <= 4'd0;
                        state <= S_INIT;
                    end
                    else if (sc == 4'd8) begin sr <= sr + 4'd1; sc <= 4'd0; end
                    else sc <= sc + 4'd1;
                end

                default: state <= S_IDLE;

            endcase
        end
    end

endmodule