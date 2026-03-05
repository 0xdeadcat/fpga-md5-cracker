// Testbench for md5_core
// Verifies MD5 against RFC 1321 test vectors
//
// Test vectors (message -> expected MD5 digest):
//   ""         -> d41d8cd98f00b204e9800998ecf8427e
//   "a"        -> 0cc175b9c0f1b6a831c399e269772661
//   "abc"      -> 900150983cd24fb0d6963f7d28e17f72
//   "password" -> 5f4dcc3b5aa765d61d8327deb882cf99

`timescale 1ns / 1ps

module tb_md5_core;

    reg clk, rst_n, start;
    reg [31:0] m0, m1, m2, m3, m4, m5, m6, m7;
    reg [31:0] m8, m9, m10, m11, m12, m13, m14, m15;
    wire [127:0] result;
    wire done;

    md5_core uut (
        .clk(clk), .rst_n(rst_n), .start(start),
        .msg_word_0(m0),   .msg_word_1(m1),   .msg_word_2(m2),   .msg_word_3(m3),
        .msg_word_4(m4),   .msg_word_5(m5),   .msg_word_6(m6),   .msg_word_7(m7),
        .msg_word_8(m8),   .msg_word_9(m9),   .msg_word_10(m10), .msg_word_11(m11),
        .msg_word_12(m12), .msg_word_13(m13), .msg_word_14(m14), .msg_word_15(m15),
        .result(result), .done(done)
    );

    // Clock: 10 ns period (100 MHz)
    always #5 clk = ~clk;

    integer test_num;
    integer pass_count;
    integer fail_count;

    // MD5 result is {A, B, C, D} where each is 32-bit
    // Standard MD5 hex digest is byte-reversed within each 32-bit word
    // e.g., MD5("") = d41d8cd9 8f00b204 e9800998 ecf8427e
    //   A = 0xd41d8cd9 stored as bytes d4,1d,8c,d9 but MD5 spec outputs A as little-endian
    //   So the digest bytes are: 01,23,45,67 -> A_le, 89,ab,cd,ef -> B_le, etc.
    // Our core outputs {A, B, C, D} as 32-bit values after adding A0+a, etc.
    // The standard digest hex string is the little-endian byte representation of A,B,C,D
    // So MD5("") = d41d8cd98f00b204e9800998ecf8427e means:
    //   A = 0xd98c1dd4 (bytes d4,1d,8c,d9 in LE = 0xd98c1dd4)
    //   B = 0x04b2008f
    //   C = 0x980980e9
    //   D = 0x7e42f8ec

    // Helper: convert standard MD5 hex digest to our {A,B,C,D} format
    // Standard hex digest: each pair of hex chars is a byte in order
    // Bytes 0-3 = A (little-endian), bytes 4-7 = B (LE), etc.
    // So byte0 is low byte of A, byte3 is high byte of A
    // A_reg = {byte3, byte2, byte1, byte0}
    // In the hex string "d41d8cd9...", byte0=0xd4, byte1=0x1d, byte2=0x8c, byte3=0xd9
    // A_reg = {0xd9, 0x8c, 0x1d, 0xd4} = 0xd98c1dd4

    // Precomputed expected values (core output format: {A_reg, B_reg, C_reg, D_reg})
    // MD5("") = d41d8cd98f00b204e9800998ecf8427e
    //   A = bswap(d41d8cd9) = d98c1dd4
    //   B = bswap(8f00b204) = 04b2008f
    //   C = bswap(e9800998) = 980980e9
    //   D = bswap(ecf8427e) = 7e42f8ec
    localparam [127:0] EXPECT_EMPTY = 128'hd98c1dd4_04b2008f_980980e9_7e42f8ec;

    // MD5("a") = 0cc175b9c0f1b6a831c399e269772661
    //   A = bswap(0cc175b9) = b975c10c
    //   B = bswap(c0f1b6a8) = a8b6f1c0
    //   C = bswap(31c399e2) = e299c331
    //   D = bswap(69772661) = 61267769
    localparam [127:0] EXPECT_A = 128'hb975c10c_a8b6f1c0_e299c331_61267769;

    // MD5("abc") = 900150983cd24fb0d6963f7d28e17f72
    //   A = bswap(90015098) = 98500190
    //   B = bswap(3cd24fb0) = b04fd23c
    //   C = bswap(d6963f7d) = 7d3f96d6
    //   D = bswap(28e17f72) = 727fe128
    localparam [127:0] EXPECT_ABC = 128'h98500190_b04fd23c_7d3f96d6_727fe128;

    // MD5("password") = 5f4dcc3b5aa765d61d8327deb882cf99
    //   A = bswap(5f4dcc3b) = 3bcc4d5f
    //   B = bswap(5aa765d6) = d665a75a
    //   C = bswap(1d8327de) = de27831d
    //   D = bswap(b882cf99) = 99cf82b8
    localparam [127:0] EXPECT_PASSWORD = 128'h3bcc4d5f_d665a75a_de27831d_99cf82b8;

    task clear_msg;
        begin
            m0=0; m1=0; m2=0; m3=0; m4=0; m5=0; m6=0; m7=0;
            m8=0; m9=0; m10=0; m11=0; m12=0; m13=0; m14=0; m15=0;
        end
    endtask

    task run_test;
        input [127:0] expected;
        input [8*20-1:0] test_name;
        begin
            test_num = test_num + 1;
            start = 1;
            @(posedge clk);
            start = 0;
            // Wait for done
            @(posedge done);
            @(posedge clk);  // sample result one cycle after done
            if (result == expected) begin
                $display("PASS test %0d (%0s): %032h", test_num, test_name, result);
                pass_count = pass_count + 1;
            end else begin
                $display("FAIL test %0d (%0s):", test_num, test_name);
                $display("  Expected: %032h", expected);
                $display("  Got:      %032h", result);
                fail_count = fail_count + 1;
            end
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; start = 0;
        test_num = 0; pass_count = 0; fail_count = 0;
        clear_msg;

        // Reset
        #20 rst_n = 1;
        @(posedge clk);

        // ---- Test 1: MD5("") ----
        // Padded message: 0x80 at byte 0, length = 0 bits at M[14]
        // M[0] = 0x00000080 (byte 0 = 0x80, bytes 1-3 = 0, little-endian)
        // M[14] = 0 (length = 0 bits)
        clear_msg;
        m0 = 32'h00000080;
        // m14 = 0 (0 bits length)
        run_test(EXPECT_EMPTY, "MD5_empty");

        // ---- Test 2: MD5("a") ----
        // "a" = 0x61, then 0x80 padding
        // M[0] = 0x00008061 (byte0=0x61, byte1=0x80, bytes 2-3=0, LE)
        // M[14] = 8 (8 bits = 1 byte)
        clear_msg;
        m0 = 32'h00008061;
        m14 = 32'h00000008;
        run_test(EXPECT_A, "MD5_a");

        // ---- Test 3: MD5("abc") ----
        // "abc" = 0x61,0x62,0x63, then 0x80
        // M[0] = 0x80636261 (byte0=a, byte1=b, byte2=c, byte3=0x80, LE)
        // M[14] = 24 (24 bits = 3 bytes)
        clear_msg;
        m0 = 32'h80636261;
        m14 = 32'h00000018;
        run_test(EXPECT_ABC, "MD5_abc");

        // ---- Test 4: MD5("password") ----
        // "password" = 70 61 73 73 77 6f 72 64 (8 bytes)
        // M[0] = 0x73736170 (p=70, a=61, s=73, s=73, LE)
        // M[1] = 0x64726f77 (w=77, o=6f, r=72, d=64, LE)
        // M[2] = 0x00000080 (0x80 padding byte)
        // M[14] = 64 (64 bits = 8 bytes)
        clear_msg;
        m0 = 32'h73736170;
        m1 = 32'h64726f77;
        m2 = 32'h00000080;
        m14 = 32'h00000040;
        run_test(EXPECT_PASSWORD, "MD5_password");

        // ---- Summary ----
        $display("");
        $display("==========================================");
        $display("  MD5 Core Testbench: %0d passed, %0d failed", pass_count, fail_count);
        $display("==========================================");

        if (fail_count > 0)
            $display("  *** FAILURES DETECTED ***");
        else
            $display("  All tests passed!");

        $finish;
    end

endmodule
