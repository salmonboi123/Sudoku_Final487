module vga_draw (
    input  logic [9:0]  hc,               // current pixel position
    input  logic [9:0]  vc,
    input  logic        active,           // 1 inside the visible area

    input  logic [3:0]  board     [9][9], // digits to draw, 0 = blank
    input  logic        given     [9][9], // 1 = clue
    input  logic        by_solver [9][9], // 1 = placed by the solver
    input  logic        conflict  [9][9], // 1 = clashes with a peer
    input  logic [3:0]  cur_r,            // cursor position
    input  logic [3:0]  cur_c,
    input  logic        solved,           // green border
    input  logic        solve_fail,       // red border

    output logic [11:0] color             // {red, green, blue}, 4 bits each
);

    //------------------------------------------------------------------
    // Layout: 450x450 grid of 50x50 cells, top-left corner at (95, 15)
    //------------------------------------------------------------------
    localparam int GX      = 95;
    localparam int GY      = 15;
    localparam int CELL_PX = 50;
    localparam int GSZ     = 9 * CELL_PX;     // 450

    //------------------------------------------------------------------
    // Colours (12-bit RGB)
    //------------------------------------------------------------------
    localparam logic [11:0] C_BLACK    = 12'h000;
    localparam logic [11:0] C_SOLVED   = 12'h0A2;   // green border
    localparam logic [11:0] C_FAIL     = 12'hA00;   // red border
    localparam logic [11:0] C_CELL     = 12'h112;   // cell background
    localparam logic [11:0] C_CURSOR   = 12'h357;   // cursor cell
    localparam logic [11:0] C_THIN     = 12'h555;   // lines between cells
    localparam logic [11:0] C_THICK    = 12'hFFF;   // lines around 3x3 boxes
    localparam logic [11:0] C_CLUE     = 12'hFFF;   // white
    localparam logic [11:0] C_PLAYER   = 12'h4DF;   // cyan
    localparam logic [11:0] C_SOLVER   = 12'hFE0;   // yellow
    localparam logic [11:0] C_CONFLICT = 12'hF33;   // red

    //------------------------------------------------------------------
    // 5x7 font for 1-9: row 0 in the MSBs, leftmost pixel = MSB of a row
    //------------------------------------------------------------------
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

    logic [9:0] gx, gy;              // position relative to the grid
    logic       in_grid;
    logic [3:0] col, row;            // which cell
    logic [5:0] lx, ly;              // position inside that cell, 0..49
    logic [3:0] val;
    logic       thick, thin;
    logic       in_digit, digit_px;
    logic [4:0] dx, dy;
    logic [4:0] frow;

    //------------------------------------------------------------------
    // Work out what is under the current pixel and pick its colour
    //------------------------------------------------------------------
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

        // grid lines
        thick = (gx < 2) || (gx >= GSZ - 2) || (gx >= 149 && gx < 152) || (gx >= 299 && gx < 302) ||
                (gy < 2) || (gy >= GSZ - 2) || (gy >= 149 && gy < 152) || (gy >= 299 && gy < 302);
        thin  = (lx == 0) || (lx == CELL_PX - 1) || (ly == 0) || (ly == CELL_PX - 1);

        // digit = font scaled 4x -> 20x28 px, centred in the cell
        in_digit = (lx >= 15) && (lx < 35) && (ly >= 11) && (ly < 39);
        dx       = 5'(lx - 6'd15);
        dy       = 5'(ly - 6'd11);
        frow     = font_row(val, dy[4:2]);
        digit_px = in_digit && (val != 4'd0) && frow[3'd4 - dx[4:2]];

        // colour priority (later wins)
        color = C_BLACK;
        if (active) begin
            color = solved     ? C_SOLVED :
                    solve_fail ? C_FAIL   : C_BLACK;
            if (in_grid) begin
                color = (row == cur_r && col == cur_c) ? C_CURSOR : C_CELL;
                if (digit_px)
                    color = conflict[row][col]  ? C_CONFLICT :
                            given[row][col]     ? C_CLUE     :
                            by_solver[row][col] ? C_SOLVER   : C_PLAYER;
                if (thin)  color = C_THIN;
                if (thick) color = C_THICK;
            end
        end
    end

endmodule
