module debounce #(
    parameter int N = 20               // 2^20 clocks = ~10 ms at 100 MHz
) (
    input  logic clk,                  // system clock (100 MHz)
    input  logic btn,                  // raw push-button

    output logic pulse                 // one-clock pulse on each press
);

    logic [1:0]   sync  = '0;          // input synchronizer
    logic [N-1:0] cnt   = '0;          // time the input has been different
    logic         state = 1'b0;        // debounced button level

    //------------------------------------------------------------------
    // The button must hold its new level for ~10 ms before it counts.
    // A pulse is sent on the press only, not the release.
    //------------------------------------------------------------------
    always_ff @(posedge clk) begin
        sync  <= {sync[0], btn};
        pulse <= 1'b0;

        if (sync[1] != state) begin
            cnt <= cnt + 1'b1;
            if (&cnt) begin
                state <= sync[1];
                pulse <= sync[1];
                cnt   <= '0;
            end
        end
        else cnt <= '0;
    end

endmodule
