// UART Receiver - 115200 baud, 8N1
// 16x oversampling

module uart_rx (
    input         clk,       // 125 MHz
    input         rst_n,
    input         rx_in,
    output reg [7:0] rx_data,
    output reg    rx_valid
);

    // 16x oversampling: 40_000_000 / (115_200 * 16) = 21.7 -> 22
    localparam OVERSAMPLE_DIV = 22;
    // Full bit period: 40_000_000 / 115_200 = 347
    localparam BAUD_DIV = 347;

    reg [6:0]  sample_cnt;
    reg [10:0] baud_cnt;
    reg [3:0]  bit_cnt;
    reg [7:0]  shift_reg;
    reg [1:0]  rx_sync;     // synchronizer
    reg        rx_filtered;
    reg        receiving;

    // Double-flop synchronizer for rx input
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_sync <= 2'b11;
        end else begin
            rx_sync <= {rx_sync[0], rx_in};
        end
    end

    wire rx_s = rx_sync[1];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_data <= 8'd0;
            rx_valid <= 1'b0;
            baud_cnt <= 11'd0;
            bit_cnt <= 4'd0;
            shift_reg <= 8'd0;
            receiving <= 1'b0;
            sample_cnt <= 7'd0;
        end else begin
            rx_valid <= 1'b0;

            if (!receiving) begin
                // Wait for start bit (falling edge)
                if (!rx_s) begin
                    receiving <= 1'b1;
                    baud_cnt <= 11'd0;
                    bit_cnt <= 4'd0;
                    // Sample at mid-bit: wait 1.5 bit periods
                    sample_cnt <= 7'd0;
                end
            end else begin
                if (baud_cnt == BAUD_DIV - 1) begin
                    baud_cnt <= 11'd0;

                    if (bit_cnt == 4'd0) begin
                        // Verify start bit at mid-point
                        if (rx_s) begin
                            // False start, abort
                            receiving <= 1'b0;
                        end else begin
                            bit_cnt <= 4'd1;
                        end
                    end else if (bit_cnt <= 4'd8) begin
                        // Sample data bits
                        shift_reg <= {rx_s, shift_reg[7:1]};
                        bit_cnt <= bit_cnt + 4'd1;
                    end else begin
                        // Stop bit
                        if (rx_s) begin
                            // Valid byte received
                            rx_data <= shift_reg;
                            rx_valid <= 1'b1;
                        end
                        receiving <= 1'b0;
                    end
                end else begin
                    baud_cnt <= baud_cnt + 11'd1;
                end

                // For first bit, wait half a bit period to sample mid-bit
                if (bit_cnt == 4'd0 && baud_cnt == (BAUD_DIV / 2) - 1) begin
                    baud_cnt <= BAUD_DIV - 1;  // Force sample now
                end
            end
        end
    end

endmodule
