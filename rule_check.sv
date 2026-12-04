module rule_check (
    input  logic [3:0] board [9][9],   // current board, 0 = blank

    output logic       conflict [9][9],// 1 = cell clashes with a peer
    output logic       any_conflict,   // 1 = at least one clash
    output logic       solved          // 1 = full board, no clashes
);

    logic all_filled;

    //------------------------------------------------------------------
    // A cell clashes if another cell in its row, column or 3x3 box holds
    // the same non-zero digit. The loop bounds are constants, so
    // synthesis only builds comparators for each cell's 20 peers.
    //------------------------------------------------------------------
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
                            (r == r2 || c == c2 ||
                             ((r / 3) == (r2 / 3) && (c / 3) == (c2 / 3)))) begin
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

endmodule
