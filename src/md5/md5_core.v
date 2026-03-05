// MD5 hash engine
// Implements RFC 1321 MD5 on a single 512-bit message block
// 1 round per clock => 66 cycles per hash (1 init + 64 rounds + 1 finalize)
//
// Interface:
//   start      - pulse high to begin hashing
//   msg_word[] - 16 x 32-bit words of padded message (little-endian)
//   result     - 128-bit hash output (A,B,C,D packed big-endian: {A, B, C, D})
//   done       - pulses high for 1 cycle when result is valid

module md5_core (
    input         clk,
    input         rst_n,
    input         start,
    input  [31:0] msg_word_0,  msg_word_1,  msg_word_2,  msg_word_3,
    input  [31:0] msg_word_4,  msg_word_5,  msg_word_6,  msg_word_7,
    input  [31:0] msg_word_8,  msg_word_9,  msg_word_10, msg_word_11,
    input  [31:0] msg_word_12, msg_word_13, msg_word_14, msg_word_15,
    output [127:0] result,
    output reg     done
);

    // =============================================
    // MD5 initial hash values (RFC 1321)
    // =============================================
    localparam [31:0] A0 = 32'h67452301;
    localparam [31:0] B0 = 32'hEFCDAB89;
    localparam [31:0] C0 = 32'h98BADCFE;
    localparam [31:0] D0 = 32'h10325476;

    // =============================================
    // T[i] constants: floor(2^32 * abs(sin(i+1))) for i=0..63
    // =============================================
    function [31:0] T;
        input [5:0] i;
        begin
            case (i)
                6'd0:  T = 32'hd76aa478; 6'd1:  T = 32'he8c7b756;
                6'd2:  T = 32'h242070db; 6'd3:  T = 32'hc1bdceee;
                6'd4:  T = 32'hf57c0faf; 6'd5:  T = 32'h4787c62a;
                6'd6:  T = 32'ha8304613; 6'd7:  T = 32'hfd469501;
                6'd8:  T = 32'h698098d8; 6'd9:  T = 32'h8b44f7af;
                6'd10: T = 32'hffff5bb1; 6'd11: T = 32'h895cd7be;
                6'd12: T = 32'h6b901122; 6'd13: T = 32'hfd987193;
                6'd14: T = 32'ha679438e; 6'd15: T = 32'h49b40821;
                6'd16: T = 32'hf61e2562; 6'd17: T = 32'hc040b340;
                6'd18: T = 32'h265e5a51; 6'd19: T = 32'he9b6c7aa;
                6'd20: T = 32'hd62f105d; 6'd21: T = 32'h02441453;
                6'd22: T = 32'hd8a1e681; 6'd23: T = 32'he7d3fbc8;
                6'd24: T = 32'h21e1cde6; 6'd25: T = 32'hc33707d6;
                6'd26: T = 32'hf4d50d87; 6'd27: T = 32'h455a14ed;
                6'd28: T = 32'ha9e3e905; 6'd29: T = 32'hfcefa3f8;
                6'd30: T = 32'h676f02d9; 6'd31: T = 32'h8d2a4c8a;
                6'd32: T = 32'hfffa3942; 6'd33: T = 32'h8771f681;
                6'd34: T = 32'h6d9d6122; 6'd35: T = 32'hfde5380c;
                6'd36: T = 32'ha4beea44; 6'd37: T = 32'h4bdecfa9;
                6'd38: T = 32'hf6bb4b60; 6'd39: T = 32'hbebfbc70;
                6'd40: T = 32'h289b7ec6; 6'd41: T = 32'heaa127fa;
                6'd42: T = 32'hd4ef3085; 6'd43: T = 32'h04881d05;
                6'd44: T = 32'hd9d4d039; 6'd45: T = 32'he6db99e5;
                6'd46: T = 32'h1fa27cf8; 6'd47: T = 32'hc4ac5665;
                6'd48: T = 32'hf4292244; 6'd49: T = 32'h432aff97;
                6'd50: T = 32'hab9423a7; 6'd51: T = 32'hfc93a039;
                6'd52: T = 32'h655b59c3; 6'd53: T = 32'h8f0ccc92;
                6'd54: T = 32'hffeff47d; 6'd55: T = 32'h85845dd1;
                6'd56: T = 32'h6fa87e4f; 6'd57: T = 32'hfe2ce6e0;
                6'd58: T = 32'ha3014314; 6'd59: T = 32'h4e0811a1;
                6'd60: T = 32'hf7537e82; 6'd61: T = 32'hbd3af235;
                6'd62: T = 32'h2ad7d2bb; 6'd63: T = 32'heb86d391;
            endcase
        end
    endfunction

    // =============================================
    // Shift amounts s[i] per round
    // =============================================
    function [4:0] S;
        input [5:0] i;
        begin
            case (i)
                // Round 1 (F): 7,12,17,22 repeating
                6'd0:  S = 5'd7;  6'd1:  S = 5'd12; 6'd2:  S = 5'd17; 6'd3:  S = 5'd22;
                6'd4:  S = 5'd7;  6'd5:  S = 5'd12; 6'd6:  S = 5'd17; 6'd7:  S = 5'd22;
                6'd8:  S = 5'd7;  6'd9:  S = 5'd12; 6'd10: S = 5'd17; 6'd11: S = 5'd22;
                6'd12: S = 5'd7;  6'd13: S = 5'd12; 6'd14: S = 5'd17; 6'd15: S = 5'd22;
                // Round 2 (G): 5,9,14,20 repeating
                6'd16: S = 5'd5;  6'd17: S = 5'd9;  6'd18: S = 5'd14; 6'd19: S = 5'd20;
                6'd20: S = 5'd5;  6'd21: S = 5'd9;  6'd22: S = 5'd14; 6'd23: S = 5'd20;
                6'd24: S = 5'd5;  6'd25: S = 5'd9;  6'd26: S = 5'd14; 6'd27: S = 5'd20;
                6'd28: S = 5'd5;  6'd29: S = 5'd9;  6'd30: S = 5'd14; 6'd31: S = 5'd20;
                // Round 3 (H): 4,11,16,23 repeating
                6'd32: S = 5'd4;  6'd33: S = 5'd11; 6'd34: S = 5'd16; 6'd35: S = 5'd23;
                6'd36: S = 5'd4;  6'd37: S = 5'd11; 6'd38: S = 5'd16; 6'd39: S = 5'd23;
                6'd40: S = 5'd4;  6'd41: S = 5'd11; 6'd42: S = 5'd16; 6'd43: S = 5'd23;
                6'd44: S = 5'd4;  6'd45: S = 5'd11; 6'd46: S = 5'd16; 6'd47: S = 5'd23;
                // Round 4 (I): 6,10,15,21 repeating
                6'd48: S = 5'd6;  6'd49: S = 5'd10; 6'd50: S = 5'd15; 6'd51: S = 5'd21;
                6'd52: S = 5'd6;  6'd53: S = 5'd10; 6'd54: S = 5'd15; 6'd55: S = 5'd21;
                6'd56: S = 5'd6;  6'd57: S = 5'd10; 6'd58: S = 5'd15; 6'd59: S = 5'd21;
                6'd60: S = 5'd6;  6'd61: S = 5'd10; 6'd62: S = 5'd15; 6'd63: S = 5'd21;
            endcase
        end
    endfunction

    // =============================================
    // Message schedule index g per round
    // =============================================
    function [3:0] G;
        input [5:0] i;
        reg [3:0] g_val;
        begin
            if (i < 6'd16)
                // Round 1: g = i
                g_val = i[3:0];
            else if (i < 6'd32)
                // Round 2: g = (5*i + 1) mod 16
                g_val = ((5 * i + 1) & 6'h0F);
            else if (i < 6'd48)
                // Round 3: g = (3*i + 5) mod 16
                g_val = ((3 * i + 5) & 6'h0F);
            else
                // Round 4: g = (7*i) mod 16
                g_val = ((7 * i) & 6'h0F);
            G = g_val;
        end
    endfunction

    // =============================================
    // Round function F (depends on round group)
    // =============================================
    function [31:0] round_F;
        input [5:0] i;
        input [31:0] b, c, d;
        begin
            if (i < 6'd16)
                round_F = (b & c) | (~b & d);       // F
            else if (i < 6'd32)
                round_F = (d & b) | (~d & c);       // G
            else if (i < 6'd48)
                round_F = b ^ c ^ d;                // H
            else
                round_F = c ^ (b | ~d);             // I
        end
    endfunction

    // =============================================
    // Left rotate 32-bit value
    // =============================================
    function [31:0] rotl;
        input [31:0] x;
        input [4:0]  n;
        begin
            rotl = (x << n) | (x >> (5'd32 - n));
        end
    endfunction

    // =============================================
    // Message word MUX
    // =============================================
    function [31:0] get_msg;
        input [3:0] idx;
        begin
            case (idx)
                4'd0:  get_msg = msg_word_0;  4'd1:  get_msg = msg_word_1;
                4'd2:  get_msg = msg_word_2;  4'd3:  get_msg = msg_word_3;
                4'd4:  get_msg = msg_word_4;  4'd5:  get_msg = msg_word_5;
                4'd6:  get_msg = msg_word_6;  4'd7:  get_msg = msg_word_7;
                4'd8:  get_msg = msg_word_8;  4'd9:  get_msg = msg_word_9;
                4'd10: get_msg = msg_word_10; 4'd11: get_msg = msg_word_11;
                4'd12: get_msg = msg_word_12; 4'd13: get_msg = msg_word_13;
                4'd14: get_msg = msg_word_14; 4'd15: get_msg = msg_word_15;
            endcase
        end
    endfunction

    // =============================================
    // State machine
    // =============================================
    localparam S_IDLE    = 2'd0;
    localparam S_RUNNING = 2'd1;
    localparam S_DONE    = 2'd2;

    reg [1:0]  state;
    reg [5:0]  round_cnt;   // 0-63
    reg [31:0] a, b, c, d;

    // Combinational round logic
    wire [31:0] f_out   = round_F(round_cnt, b, c, d);
    wire [3:0]  g_idx   = G(round_cnt);
    wire [31:0] m_val   = get_msg(g_idx);
    wire [31:0] t_val   = T(round_cnt);
    wire [4:0]  s_val   = S(round_cnt);

    wire [31:0] sum1    = f_out + a;
    wire [31:0] sum2    = sum1 + t_val;
    wire [31:0] sum3    = sum2 + m_val;
    wire [31:0] rotated = rotl(sum3, s_val);
    wire [31:0] new_b   = b + rotated;

    // Final result: add initial values back
    // Output as {A, B, C, D} with A in MSB (standard MD5 digest byte order)
    reg [31:0] a_final, b_final, c_final, d_final;
    assign result = {a_final, b_final, c_final, d_final};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            done      <= 1'b0;
            round_cnt <= 6'd0;
            a <= 32'd0; b <= 32'd0; c <= 32'd0; d <= 32'd0;
            a_final <= 32'd0; b_final <= 32'd0;
            c_final <= 32'd0; d_final <= 32'd0;
        end else begin
            done <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (start) begin
                        a <= A0;
                        b <= B0;
                        c <= C0;
                        d <= D0;
                        round_cnt <= 6'd0;
                        state <= S_RUNNING;
                    end
                end

                S_RUNNING: begin
                    // MD5 round update:
                    //   new_a = d
                    //   new_b = b + ROTL(a + F(b,c,d) + T[i] + M[g], s[i])
                    //   new_c = b
                    //   new_d = c
                    a <= d;
                    b <= new_b;
                    c <= b;
                    d <= c;

                    if (round_cnt == 6'd63) begin
                        // Finalize: add initial values
                        a_final <= A0 + d;      // d becomes new a after this round
                        b_final <= B0 + new_b;  // new_b is the new b
                        c_final <= C0 + b;      // b becomes new c
                        d_final <= D0 + c;      // c becomes new d
                        state <= S_DONE;
                    end else begin
                        round_cnt <= round_cnt + 6'd1;
                    end
                end

                S_DONE: begin
                    done  <= 1'b1;
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
