// MD5 crack engine - Base-95 password enumeration
// Enumerates printable ASCII passwords (0x20-0x7E) and checks MD5 hash.
// Each engine starts at digit[0]=CORE_ID and increments digit[0] by STEP (=NUM_CORES).
// Passwords of length 1..8 are searched sequentially.
//
// Changes from DES version:
//   - No salt port (raw MD5)
//   - target_hash is 128 bits (was 64)
//   - match_key is 64 bits (8-bit chars x 8, was 56 bits with 7-bit chars)
//   - Message block construction for MD5 padding (little-endian, 0x80, length)

module md5_crack_engine #(
    parameter CORE_ID = 0
)(
    input          clk,
    input          rst_n,
    input          start,
    input          stop,
    input  [127:0] target_hash,
    input  [15:0]  step,
    output reg     match_found,
    output [63:0]  match_key,
    output reg     active,
    output reg [31:0] keys_checked
);

    // Base-95 digit registers (values 0..94)
    reg [6:0] digit [0:7];
    // Current password length being searched (1..8)
    reg [3:0] pw_len;

    // --- Password to 64-bit key (8-bit per char, MSB first) ---
    // digit[N-1] = first password character (MSB)
    // digit[0]   = last password character (fastest changing)
    // Each character = digit + 32 (ASCII offset), packed into 8-bit slots
    reg [63:0] current_key;

    // Character byte helper wires (8-bit ASCII)
    wire [7:0] char0 = {1'b0, digit[0] + 7'd32};
    wire [7:0] char1 = {1'b0, digit[1] + 7'd32};
    wire [7:0] char2 = {1'b0, digit[2] + 7'd32};
    wire [7:0] char3 = {1'b0, digit[3] + 7'd32};
    wire [7:0] char4 = {1'b0, digit[4] + 7'd32};
    wire [7:0] char5 = {1'b0, digit[5] + 7'd32};
    wire [7:0] char6 = {1'b0, digit[6] + 7'd32};
    wire [7:0] char7 = {1'b0, digit[7] + 7'd32};

    always @(*) begin
        current_key = 64'd0;
        case (pw_len)
            4'd1: current_key = {char0, 56'd0};
            4'd2: current_key = {char1, char0, 48'd0};
            4'd3: current_key = {char2, char1, char0, 40'd0};
            4'd4: current_key = {char3, char2, char1, char0, 32'd0};
            4'd5: current_key = {char4, char3, char2, char1, char0, 24'd0};
            4'd6: current_key = {char5, char4, char3, char2, char1, char0, 16'd0};
            4'd7: current_key = {char6, char5, char4, char3, char2, char1, char0, 8'd0};
            4'd8: current_key = {char7, char6, char5, char4, char3, char2, char1, char0};
            default: current_key = 64'd0;
        endcase
    end

    // Latch the key when a match is found
    reg [63:0] match_key_reg;
    assign match_key = match_key_reg;

    // --- MD5 message block construction (combinational) ---
    // Password bytes packed into little-endian 32-bit words with MD5 padding
    // M[0..15] = 16 x 32-bit words
    // Password chars go in byte order: char0 at byte0 of M[0], char1 at byte1, etc.
    // After last char: 0x80 byte, then zeros, M[14] = bit_length (LE)
    reg [31:0] msg [0:15];

    // Password bytes in message order (byte 0 = first char, byte pw_len-1 = last char)
    // digit[pw_len-1] is the first char, digit[0] is the last char
    // So pw_byte[0] = char of digit[pw_len-1], pw_byte[1] = char of digit[pw_len-2], etc.
    // pw_byte[k] = char of digit[pw_len-1-k] when k < pw_len
    reg [7:0] pw_byte [0:7];
    always @(*) begin
        // Default all to 0
        pw_byte[0] = 8'd0; pw_byte[1] = 8'd0; pw_byte[2] = 8'd0; pw_byte[3] = 8'd0;
        pw_byte[4] = 8'd0; pw_byte[5] = 8'd0; pw_byte[6] = 8'd0; pw_byte[7] = 8'd0;
        case (pw_len)
            4'd1: begin
                pw_byte[0] = char0;
            end
            4'd2: begin
                pw_byte[0] = char1; pw_byte[1] = char0;
            end
            4'd3: begin
                pw_byte[0] = char2; pw_byte[1] = char1; pw_byte[2] = char0;
            end
            4'd4: begin
                pw_byte[0] = char3; pw_byte[1] = char2; pw_byte[2] = char1; pw_byte[3] = char0;
            end
            4'd5: begin
                pw_byte[0] = char4; pw_byte[1] = char3; pw_byte[2] = char2; pw_byte[3] = char1;
                pw_byte[4] = char0;
            end
            4'd6: begin
                pw_byte[0] = char5; pw_byte[1] = char4; pw_byte[2] = char3; pw_byte[3] = char2;
                pw_byte[4] = char1; pw_byte[5] = char0;
            end
            4'd7: begin
                pw_byte[0] = char6; pw_byte[1] = char5; pw_byte[2] = char4; pw_byte[3] = char3;
                pw_byte[4] = char2; pw_byte[5] = char1; pw_byte[6] = char0;
            end
            4'd8: begin
                pw_byte[0] = char7; pw_byte[1] = char6; pw_byte[2] = char5; pw_byte[3] = char4;
                pw_byte[4] = char3; pw_byte[5] = char2; pw_byte[6] = char1; pw_byte[7] = char0;
            end
            default: ;
        endcase
    end

    // Build 64-byte message block
    // Byte layout: [pw_byte 0..pw_len-1][0x80][zeros...][length at bytes 56-59]
    // As little-endian 32-bit words: M[word] = {byte3, byte2, byte1, byte0}
    // where byte0 is at the lowest address
    wire [7:0] raw_byte [0:63];

    genvar gbi;
    generate
        // Bytes 0..7: password chars or 0x80 padding or 0x00
        for (gbi = 0; gbi < 8; gbi = gbi + 1) begin : gen_pw_bytes
            assign raw_byte[gbi] =
                (gbi < pw_len)  ? pw_byte[gbi] :
                (gbi == pw_len) ? 8'h80 :
                8'd0;
        end
        // Byte 8: 0x80 if pw_len==8, else 0x00
        assign raw_byte[8] = (pw_len == 4'd8) ? 8'h80 : 8'd0;
        // Bytes 9..55: always 0x00
        for (gbi = 9; gbi < 56; gbi = gbi + 1) begin : gen_zero_bytes
            assign raw_byte[gbi] = 8'd0;
        end
        // Byte 56: low byte of bit length (pw_len * 8)
        assign raw_byte[56] = {1'b0, pw_len, 3'b000};
        // Bytes 57..63: upper bytes of length (always 0 for pw_len <= 8)
        for (gbi = 57; gbi < 64; gbi = gbi + 1) begin : gen_len_hi_bytes
            assign raw_byte[gbi] = 8'd0;
        end
    endgenerate

    // Pack bytes into 32-bit little-endian words
    integer mi;
    always @(*) begin
        for (mi = 0; mi < 16; mi = mi + 1) begin
            msg[mi] = {raw_byte[mi*4+3], raw_byte[mi*4+2], raw_byte[mi*4+1], raw_byte[mi*4]};
        end
    end

    // --- MD5 core instance ---
    reg         core_start;
    wire [127:0] core_result;
    wire         core_done;

    md5_core u_core (
        .clk    (clk),
        .rst_n  (rst_n),
        .start  (core_start),
        .msg_word_0 (msg[0]),  .msg_word_1 (msg[1]),  .msg_word_2 (msg[2]),  .msg_word_3 (msg[3]),
        .msg_word_4 (msg[4]),  .msg_word_5 (msg[5]),  .msg_word_6 (msg[6]),  .msg_word_7 (msg[7]),
        .msg_word_8 (msg[8]),  .msg_word_9 (msg[9]),  .msg_word_10(msg[10]), .msg_word_11(msg[11]),
        .msg_word_12(msg[12]), .msg_word_13(msg[13]), .msg_word_14(msg[14]), .msg_word_15(msg[15]),
        .result (core_result),
        .done   (core_done)
    );

    // --- Base-95 carry chain (combinational) ---
    wire [7:0] sum0;
    wire       carry0;
    wire [6:0] next_digit0;

    assign sum0 = {1'b0, digit[0]} + {1'b0, step[6:0]};
    assign carry0 = (sum0 >= 8'd95) ? 1'b1 : 1'b0;
    assign next_digit0 = carry0 ? (sum0 - 8'd95) : sum0[6:0];

    wire [7:0] sum1;   wire carry1; wire [6:0] next_digit1;
    wire [7:0] sum2;   wire carry2; wire [6:0] next_digit2;
    wire [7:0] sum3;   wire carry3; wire [6:0] next_digit3;
    wire [7:0] sum4;   wire carry4; wire [6:0] next_digit4;
    wire [7:0] sum5;   wire carry5; wire [6:0] next_digit5;
    wire [7:0] sum6;   wire carry6; wire [6:0] next_digit6;
    wire [7:0] sum7;   wire carry7; wire [6:0] next_digit7;

    assign sum1 = {1'b0, digit[1]} + {7'd0, carry0};
    assign carry1 = (sum1 >= 8'd95) ? 1'b1 : 1'b0;
    assign next_digit1 = carry1 ? (sum1 - 8'd95) : sum1[6:0];

    assign sum2 = {1'b0, digit[2]} + {7'd0, carry1};
    assign carry2 = (sum2 >= 8'd95) ? 1'b1 : 1'b0;
    assign next_digit2 = carry2 ? (sum2 - 8'd95) : sum2[6:0];

    assign sum3 = {1'b0, digit[3]} + {7'd0, carry2};
    assign carry3 = (sum3 >= 8'd95) ? 1'b1 : 1'b0;
    assign next_digit3 = carry3 ? (sum3 - 8'd95) : sum3[6:0];

    assign sum4 = {1'b0, digit[4]} + {7'd0, carry3};
    assign carry4 = (sum4 >= 8'd95) ? 1'b1 : 1'b0;
    assign next_digit4 = carry4 ? (sum4 - 8'd95) : sum4[6:0];

    assign sum5 = {1'b0, digit[5]} + {7'd0, carry4};
    assign carry5 = (sum5 >= 8'd95) ? 1'b1 : 1'b0;
    assign next_digit5 = carry5 ? (sum5 - 8'd95) : sum5[6:0];

    assign sum6 = {1'b0, digit[6]} + {7'd0, carry5};
    assign carry6 = (sum6 >= 8'd95) ? 1'b1 : 1'b0;
    assign next_digit6 = carry6 ? (sum6 - 8'd95) : sum6[6:0];

    assign sum7 = {1'b0, digit[7]} + {7'd0, carry6};
    assign carry7 = (sum7 >= 8'd95) ? 1'b1 : 1'b0;
    assign next_digit7 = carry7 ? (sum7 - 8'd95) : sum7[6:0];

    // Overflow: carry propagated past the current pw_len's most significant digit
    reg overflow;
    always @(*) begin
        case (pw_len)
            4'd1: overflow = carry0;
            4'd2: overflow = carry1;
            4'd3: overflow = carry2;
            4'd4: overflow = carry3;
            4'd5: overflow = carry4;
            4'd6: overflow = carry5;
            4'd7: overflow = carry6;
            4'd8: overflow = carry7;
            default: overflow = 1'b1;
        endcase
    end

    // --- Engine state machine ---
    localparam S_IDLE    = 2'd0;
    localparam S_RUNNING = 2'd1;
    localparam S_CHECK   = 2'd2;

    reg [1:0] eng_state;

    integer di;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            eng_state     <= S_IDLE;
            core_start    <= 1'b0;
            match_found   <= 1'b0;
            active        <= 1'b0;
            keys_checked  <= 32'd0;
            match_key_reg <= 64'd0;
            pw_len        <= 4'd1;
            for (di = 0; di < 8; di = di + 1)
                digit[di] <= 7'd0;
        end else begin
            core_start  <= 1'b0;
            match_found <= 1'b0;

            case (eng_state)
                S_IDLE: begin
                    if (start) begin
                        pw_len <= 4'd1;
                        for (di = 0; di < 8; di = di + 1)
                            digit[di] <= 7'd0;
                        digit[0] <= CORE_ID[6:0];
                        keys_checked <= 32'd0;
                        active     <= 1'b1;
                        if (CORE_ID < 95) begin
                            core_start <= 1'b1;
                            eng_state  <= S_RUNNING;
                        end else begin
                            pw_len <= 4'd2;
                            digit[0] <= CORE_ID[6:0] - 7'd95;
                            digit[1] <= 7'd1;
                            core_start <= 1'b1;
                            eng_state  <= S_RUNNING;
                        end
                    end
                end

                S_RUNNING: begin
                    if (stop) begin
                        active    <= 1'b0;
                        eng_state <= S_IDLE;
                    end else if (core_done) begin
                        eng_state <= S_CHECK;
                    end
                end

                S_CHECK: begin
                    keys_checked <= keys_checked + 32'd1;
                    if (core_result == target_hash) begin
                        match_found   <= 1'b1;
                        match_key_reg <= current_key;
                    end
                    if (stop) begin
                        active    <= 1'b0;
                        eng_state <= S_IDLE;
                    end else if (overflow) begin
                        if (pw_len >= 4'd8) begin
                            active    <= 1'b0;
                            eng_state <= S_IDLE;
                        end else begin
                            pw_len <= pw_len + 4'd1;
                            for (di = 0; di < 8; di = di + 1)
                                digit[di] <= 7'd0;
                            digit[0] <= CORE_ID[6:0];
                            core_start <= 1'b1;
                            eng_state  <= S_RUNNING;
                        end
                    end else begin
                        digit[0] <= next_digit0;
                        digit[1] <= next_digit1;
                        digit[2] <= next_digit2;
                        digit[3] <= next_digit3;
                        digit[4] <= next_digit4;
                        digit[5] <= next_digit5;
                        digit[6] <= next_digit6;
                        digit[7] <= next_digit7;
                        core_start <= 1'b1;
                        eng_state  <= S_RUNNING;
                    end
                end

                default: eng_state <= S_IDLE;
            endcase
        end
    end

endmodule
