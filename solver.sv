module solver (
    input  logic       clk,            // system clock (100 MHz)
    input  logic       rst,            // power-on or new game

    input  logic       start,          // pulse: begin solving (keypad A)
    input  logic       abort,          // pulse: stop now (top restores the board)
    input  logic       slow,           // 1 = one step every ~10 ms (SW0)

    input  logic [3:0] board [9][9],   // current board, 0 = blank
    input  logic       given [9][9],   // 1 = clue

    output logic       busy,           // 1 while solving
    output logic       fail,           // one-clock pulse: no answer exists
    output logic       pass2,          // 1 = had to clear the player's entries

    output logic       wr_en,          // write request: board[wr_r][wr_c] <= wr_val
    output logic [3:0] wr_r,
    output logic [3:0] wr_c,
    output logic [3:0] wr_val,
    output logic       wipe,           // request: clear every non-clue cell

    output logic       fixed [9][9]    // cells the solver may not change
);

    //------------------------------------------------------------------
    // Backtracking Moore FSM, two passes
    //
    //   Pass 1: clues AND the player's entries are locked. If the board
    //           can be solved around them, the player's numbers are kept.
    //   Pass 2: only if pass 1 fails (or the player's entries break a
    //           rule). Player entries are cleared and the board is solved
    //           from the clues alone.
    //
    //   row_used[r][k] = 1 means digit k+1 is already in row r (same for
    //   columns and 3x3 boxes), so the legal digits for a cell are
    //   ~(row | col | box). A priority encoder picks the lowest legal
    //   digit above the cell's current value.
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
    //   Board changes go out through wr_* (one cell) and wipe (RETRY);
    //   sudoku.sv owns the board registers and applies them.
    //   slow = 1: the FSM takes one step every ~10 ms so you can watch it.
    //------------------------------------------------------------------

    typedef enum logic [3:0] {
        S_IDLE,
        S_INIT,
        S_CHK_F,
        S_SKIP_F,
        S_PICK,
        S_PLACE,
        S_CLEAR,
        S_CHK_B,
        S_SKIP_B,
        S_RELEASE,
        S_RETRY,
        S_DONE,
        S_FAIL
    } state_t;                         // state machine states

    state_t     state;
    logic [3:0] sr, sc;                // solver position
    logic [8:0] row_used [9];          // digits used in each row
    logic [8:0] col_used [9];          // digits used in each column
    logic [8:0] box_used [9];          // digits used in each 3x3 box
    logic       at_end, past_start;    // walked off either end
    logic       dup_seen;              // a locked cell broke a rule

    logic [19:0] slow_cnt = '0;        // slow-mode step timer
    logic        step_en;              // 1 = FSM may take a step this clock

    logic [3:0] s_val, s_box, s_next;
    logic [8:0] s_used, s_free;
    logic       s_found, s_dup;

    //------------------------------------------------------------------
    // Helper functions
    //------------------------------------------------------------------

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

    //------------------------------------------------------------------
    // Slow mode: one step every 2^20 clocks (~10 ms)
    //------------------------------------------------------------------

    always_ff @(posedge clk) begin
        slow_cnt <= slow_cnt + 20'd1;
    end

    assign step_en = slow ? (slow_cnt == '0) : 1'b1;

    //------------------------------------------------------------------
    // Datapath: lowest legal digit above the current cell's value
    //------------------------------------------------------------------

    always_comb begin
        s_val   = board[sr][sc];
        s_box   = box_of(sr, sc);
        s_used  = row_used[sr] | col_used[sc] | box_used[s_box];
        s_free  = ~s_used & (9'h1FF << s_val);              // only digits > s_val
        s_found = |s_free;
        s_dup   = fixed[sr][sc] && |(s_used & bit_of(s_val));   // INIT rule check
        s_next  = 4'd0;
        for (int k = 8; k >= 0; k--)                        // lowest bit wins
            if (s_free[k]) s_next = 4'(k + 1);
    end

    //------------------------------------------------------------------
    // Outputs
    //------------------------------------------------------------------

    assign busy   = (state != S_IDLE) && (state != S_DONE) && (state != S_FAIL);
    assign wr_en  = step_en && ((state == S_PLACE) || (state == S_CLEAR));
    assign wr_r   = sr;
    assign wr_c   = sc;
    assign wr_val = (state == S_PLACE) ? s_next : 4'd0;
    assign wipe   = step_en && (state == S_RETRY);

    //------------------------------------------------------------------
    // State machine
    //------------------------------------------------------------------

    always_ff @(posedge clk) begin
        fail <= 1'b0;

        if (rst || abort) begin
            state      <= S_IDLE;
            sr         <= 4'd0;
            sc         <= 4'd0;
            at_end     <= 1'b0;
            past_start <= 1'b0;
            pass2      <= 1'b0;
            dup_seen   <= 1'b0;
        end
        else if (!busy) begin
            // IDLE, DONE or FAIL: keypad A starts pass 1
            if (start) begin
                state      <= S_INIT;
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
                // lock the clues and the player's entries
                for (int r = 0; r < 9; r++)
                    for (int c = 0; c < 9; c++)
                        fixed[r][c] <= given[r][c] || (board[r][c] != 4'd0);
            end
        end
        else if (step_en) begin
            case (state)

                S_INIT: begin
                    if (fixed[sr][sc]) begin
                        row_used[sr]    <= row_used[sr]    | bit_of(s_val);
                        col_used[sc]    <= col_used[sc]    | bit_of(s_val);
                        box_used[s_box] <= box_used[s_box] | bit_of(s_val);
                        if (s_dup) dup_seen <= 1'b1;
                    end
                    if (sr == 4'd8 && sc == 4'd8) begin
                        sr <= 4'd0;
                        sc <= 4'd0;
                        if (dup_seen || s_dup) begin        // locked cells break a rule
                            if (pass2) begin fail <= 1'b1; state <= S_FAIL; end
                            else state <= S_RETRY;
                        end
                        else state <= S_CHK_F;
                    end
                    else {at_end, sr, sc} <= step_fwd(sr, sc);
                end

                S_CHK_F: begin
                    if (at_end)             state <= S_DONE;
                    else if (fixed[sr][sc]) state <= S_SKIP_F;
                    else                    state <= S_PICK;
                end

                S_SKIP_F: begin
                    {at_end, sr, sc} <= step_fwd(sr, sc);
                    state <= S_CHK_F;
                end

                S_PICK: state <= s_found ? S_PLACE : S_CLEAR;

                S_PLACE: begin
                    // digit written through wr_*; mark it used
                    row_used[sr]     <= row_used[sr]    | bit_of(s_next);
                    col_used[sc]     <= col_used[sc]    | bit_of(s_next);
                    box_used[s_box]  <= box_used[s_box] | bit_of(s_next);
                    {at_end, sr, sc} <= step_fwd(sr, sc);
                    state <= S_CHK_F;
                end

                S_CLEAR: begin
                    // 0 written through wr_*; back up
                    {past_start, sr, sc} <= step_back(sr, sc);
                    state <= S_CHK_B;
                end

                S_CHK_B: begin
                    if (past_start) begin
                        if (pass2) begin fail <= 1'b1; state <= S_FAIL; end
                        else state <= S_RETRY;
                    end
                    else if (fixed[sr][sc]) state <= S_SKIP_B;
                    else                    state <= S_RELEASE;
                end

                S_SKIP_B: begin
                    {past_start, sr, sc} <= step_back(sr, sc);
                    state <= S_CHK_B;
                end

                S_RELEASE: begin
                    row_used[sr]    <= row_used[sr]    & ~bit_of(s_val);
                    col_used[sc]    <= col_used[sc]    & ~bit_of(s_val);
                    box_used[s_box] <= box_used[s_box] & ~bit_of(s_val);
                    state <= S_PICK;
                end

                S_RETRY: begin
                    // pass 2: player entries wiped through wipe; only clues stay locked
                    for (int r = 0; r < 9; r++)
                        for (int c = 0; c < 9; c++)
                            fixed[r][c] <= given[r][c];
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
                    state      <= S_INIT;
                end

                default: state <= S_IDLE;

            endcase
        end
    end

endmodule
