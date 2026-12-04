`timescale 1ns/1ps
// 1: load a valid solution, 2: shuffle legally, 3: hide exactly 30 cells.
// Multiple solutions are allowed. No uniqueness or difficulty guarantee.
module puzzle_generator (
    input  logic clk,
    input  logic rst,  // high: restart generation; does NOT reset the LFSR
    output logic done, // high for one clock when puzzle is ready
    output logic [3:0] puzzle [9][9]
);
    localparam int NUM_SWAPS = 24;
    localparam int NUM_BLANKS = 30;

    // PIECE 1: pseudorandom bits. A nonzero initial seed is essential.
    // This runs every clock, including while reset is pressed and during play.
    // Same power-up timing gives the same sequence; this is not true randomness.
    logic [31:0] rng = 32'h1ACE_B00C;
    always_ff @(posedge clk)
        rng <= {rng[30:0], rng[31] ^ rng[21] ^ rng[1] ^ rng[0]};

    localparam logic [3:0] BASE [9][9] = '{
        '{1,2,3,4,5,6,7,8,9},
        '{4,5,6,7,8,9,1,2,3},
        '{7,8,9,1,2,3,4,5,6},
        '{2,3,4,5,6,7,8,9,1},
        '{5,6,7,8,9,1,2,3,4},
        '{8,9,1,2,3,4,5,6,7},
        '{3,4,5,6,7,8,9,1,2},
        '{6,7,8,9,1,2,3,4,5},
        '{9,1,2,3,4,5,6,7,8}
    };
    logic [3:0] work_board [9][9]; // completed answer; never cleared in HIDE

    // PIECE 2: state machine. Only PLAY in the top module accepts user edits.
    typedef enum logic [2:0] {LOAD, PICK, SWAP, COPY, HIDE, FINISH, WAIT_RESET} state_t;
    state_t state;

    // PIECE 3: counters and saved choices.
    logic [5:0] swap_count;   // completed shuffles: 0..24
    logic [6:0] hidden_count; // distinct removed cells: 0..30
    logic [1:0] swap_kind;    // 0=digit labels, 1=rows, 2=columns
    logic [3:0] choice_a, choice_b;
    wire [3:0] random_a = rng[3:0];
    wire [3:0] random_b = rng[11:8];
    wire [1:0] random_group = rng[17:16];

    always_ff @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            state <= LOAD;
            swap_count <= 0;
            hidden_count <= 0;
            swap_kind <= 0;
            choice_a <= 0;
            choice_b <= 0;
            // puzzle is ignored by the top module until done.
        end else begin
            case (state)
                LOAD: begin
                    for (int r = 0; r < 9; r++)
                        for (int c = 0; c < 9; c++)
                            work_board[r][c] <= BASE[r][c];
                    state <= PICK;
                end

                PICK: begin
                    if (swap_kind == 0) begin
                        // Convert accepted 0..8 choices into digit labels 1..9.
                        if (random_a < 9 && random_b < 9 && random_a != random_b) begin
                            choice_a <= random_a + 4'd1;
                            choice_b <= random_b + 4'd1;
                            state <= SWAP;
                        end
                    end else begin
                        // Two different rows/columns WITHIN one group of three.
                        if (random_group < 3 && random_a < 3 && random_b < 3 && random_a != random_b) begin
                            choice_a <= (4'(random_group) * 4'd3) + random_a;
                            choice_b <= (4'(random_group) * 4'd3) + random_b;
                            state <= SWAP;
                        end
                    end
                end

                SWAP: begin
                    case (swap_kind)
                        0: begin
                            // All occurrences are exchanged simultaneously.
                            for (int r = 0; r < 9; r++)
                                for (int c = 0; c < 9; c++) begin
                                    if (work_board[r][c] == choice_a)
                                        work_board[r][c] <= choice_b;
                                    else if (work_board[r][c] == choice_b)
                                        work_board[r][c] <= choice_a;
                                end
                        end
                        1: begin
                            for (int c = 0; c < 9; c++) begin
                                work_board[choice_a][c] <= work_board[choice_b][c];
                                work_board[choice_b][c] <= work_board[choice_a][c];
                            end
                        end
                        2: begin
                            for (int r = 0; r < 9; r++) begin
                                work_board[r][choice_a] <= work_board[r][choice_b];
                                work_board[r][choice_b] <= work_board[r][choice_a];
                            end
                        end
                        default: ;
                    endcase
                    swap_count <= swap_count + 6'd1;
                    swap_kind <= (swap_kind == 2) ? 2'd0 : swap_kind + 2'd1;
                    state <= (swap_count == 6'(NUM_SWAPS - 1)) ? COPY : PICK;
                end

                COPY: begin
                    // Separate cycle: see the completed LAST swap before copying.
                    for (int r = 0; r < 9; r++)
                        for (int c = 0; c < 9; c++)
                            puzzle[r][c] <= work_board[r][c];
                    state <= HIDE;
                end

                HIDE: begin
                    // Invalid coordinates or already-blank cells are retried.
                    if (random_a < 9 && random_b < 9) begin
                        if (puzzle[random_a][random_b] != 0) begin
                            puzzle[random_a][random_b] <= 0;
                            hidden_count <= hidden_count + 7'd1;
                            if (hidden_count == 7'(NUM_BLANKS - 1))
                                state <= FINISH;
                        end
                    end
                end

                FINISH: begin
                    done <= 1'b1;
                    state <= WAIT_RESET;
                end
                WAIT_RESET: ; // Hold starting puzzle; rng continues advancing.
                default: state <= LOAD;
            endcase
        end
    end
endmodule
