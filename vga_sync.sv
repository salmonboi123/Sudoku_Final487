module vga_sync (
    input  logic       clk,            // system clock (100 MHz)
    input  logic       rst,
    input  logic       pix_en,         // 25 MHz pixel enable

    output logic [9:0] hc,             // horizontal pixel count, 0..799
    output logic [9:0] vc,             // vertical line count, 0..524
    output logic       hsync,          // active low
    output logic       vsync,          // active low
    output logic       active          // 1 inside the visible 640x480 area
);

    //------------------------------------------------------------------
    // 640x480 @ 60 Hz timing (25 MHz pixel rate)
    //------------------------------------------------------------------
    localparam int H_VIS = 640, H_FP = 16, H_SYNC = 96, H_BP = 48;
    localparam int V_VIS = 480, V_FP = 10, V_SYNC = 2,  V_BP = 33;
    localparam int H_TOT = H_VIS + H_FP + H_SYNC + H_BP;   // 800
    localparam int V_TOT = V_VIS + V_FP + V_SYNC + V_BP;   // 525

    //------------------------------------------------------------------
    // Pixel and line counters
    //------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            hc <= '0;
            vc <= '0;
        end
        else if (pix_en) begin
            if (hc == H_TOT - 1) begin
                hc <= '0;
                vc <= (vc == V_TOT - 1) ? '0 : vc + 10'd1;
            end
            else hc <= hc + 10'd1;
        end
    end

    //------------------------------------------------------------------
    // Sync pulses and visible area
    //------------------------------------------------------------------
    assign hsync  = ~((hc >= H_VIS + H_FP) && (hc < H_VIS + H_FP + H_SYNC));
    assign vsync  = ~((vc >= V_VIS + V_FP) && (vc < V_VIS + V_FP + V_SYNC));
    assign active = (hc < H_VIS) && (vc < V_VIS);

endmodule
