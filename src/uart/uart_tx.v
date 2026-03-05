// UART Transmitter - 115200 baud, 8N1
// With small TX FIFO

module uart_tx (
    input         clk,       // 125 MHz
    input         rst_n,
    input  [7:0]  tx_data,
    input         tx_valid,
    output reg    tx_ready,
    output reg    tx_out
);

    // Baud rate: 40_000_000 / 115_200 = 347.2 -> 347
    localparam BAUD_DIV = 347;

    reg [10:0] baud_cnt;
    reg [3:0]  bit_cnt;    // 0=idle, 1=start, 2-9=data, 10=stop
    reg [7:0]  shift_reg;
    reg        busy;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_out <= 1'b1;    // idle high
            tx_ready <= 1'b1;
            busy <= 1'b0;
            baud_cnt <= 11'd0;
            bit_cnt <= 4'd0;
            shift_reg <= 8'd0;
        end else begin
            if (!busy) begin
                tx_ready <= 1'b1;
                if (tx_valid) begin
                    shift_reg <= tx_data;
                    busy <= 1'b1;
                    tx_ready <= 1'b0;
                    baud_cnt <= 11'd0;
                    bit_cnt <= 4'd0;
                    tx_out <= 1'b0;  // start bit
                end
            end else begin
                tx_ready <= 1'b0;
                if (baud_cnt == BAUD_DIV - 1) begin
                    baud_cnt <= 11'd0;
                    bit_cnt <= bit_cnt + 4'd1;

                    case (bit_cnt)
                        4'd0: tx_out <= shift_reg[0];  // bit 0
                        4'd1: tx_out <= shift_reg[1];
                        4'd2: tx_out <= shift_reg[2];
                        4'd3: tx_out <= shift_reg[3];
                        4'd4: tx_out <= shift_reg[4];
                        4'd5: tx_out <= shift_reg[5];
                        4'd6: tx_out <= shift_reg[6];
                        4'd7: tx_out <= shift_reg[7];  // bit 7
                        4'd8: tx_out <= 1'b1;           // stop bit
                        4'd9: begin
                            busy <= 1'b0;
                            tx_ready <= 1'b1;
                        end
                        default: begin
                            busy <= 1'b0;
                            tx_ready <= 1'b1;
                        end
                    endcase
                end else begin
                    baud_cnt <= baud_cnt + 11'd1;
                end
            end
        end
    end

endmodule
