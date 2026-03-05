// Testbench for md5_crack_engine
// Verifies that the engine finds a known password by searching
//
// Test: Search for MD5("!") = 9033e0e305f247c0c3c80d0c7848c8b3
//   "!" = 0x21 = digit value 1 (0x21 - 0x20)
//   With CORE_ID=1, step=3, pw_len=1: digit[0] starts at 1, first try matches
//
// Also test: MD5(" ") = d5e30dfc: core 0 should find it on first pw_len=1 try
//   " " = 0x20 = digit value 0

`timescale 1ns / 1ps

module tb_md5_crack_engine;

    reg clk, rst_n, start, stop;
    reg [127:0] target_hash;
    reg [15:0] step;
    wire match_found;
    wire [63:0] match_key;
    wire active;
    wire [31:0] keys_checked;

    // Use CORE_ID=0, STEP=3 for testing
    md5_crack_engine #(.CORE_ID(0)) uut (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (start),
        .stop         (stop),
        .target_hash  (target_hash),
        .step         (step),
        .match_found  (match_found),
        .match_key    (match_key),
        .active       (active),
        .keys_checked (keys_checked)
    );

    always #5 clk = ~clk;

    integer pass_count;
    integer fail_count;

    initial begin
        clk = 0; rst_n = 0; start = 0; stop = 0;
        target_hash = 128'd0;
        step = 16'd3;
        pass_count = 0;
        fail_count = 0;

        #20 rst_n = 1;
        @(posedge clk);

        // ---- Test 1: Search for MD5(" ") ----
        // " " = 0x20, which is digit value 0 = CORE_ID 0's first password
        // MD5(" ") = 7215ee9c7d9dc229d2921a40e899ec5f
        //   A = bswap(7215ee9c) = 9cee1572
        //   B = bswap(7d9dc229) = 29c29d7d
        //   C = bswap(d2921a40) = 401a92d2
        //   D = bswap(e899ec5f) = 5fec99e8
        target_hash = 128'h9cee1572_29c29d7d_401a92d2_5fec99e8;

        $display("Test 1: Searching for MD5(\" \") with CORE_ID=0, step=3...");
        start = 1;
        @(posedge clk);
        start = 0;

        // Wait for match or timeout
        fork
            begin
                @(posedge match_found);
                $display("  Match found! key=0x%016h, keys_checked=%0d", match_key, keys_checked);
                // Expected key: " " = 0x20 in MSB byte = 0x2000000000000000
                if (match_key == 64'h2000000000000000) begin
                    $display("  PASS: Correct key found");
                    pass_count = pass_count + 1;
                end else begin
                    $display("  FAIL: Wrong key. Expected 0x2000000000000000, got 0x%016h", match_key);
                    fail_count = fail_count + 1;
                end
            end
            begin
                #500000;  // Timeout after 500us
                $display("  FAIL: Timeout - no match found");
                fail_count = fail_count + 1;
            end
        join_any
        disable fork;

        // Stop and reset
        stop = 1;
        @(posedge clk);
        stop = 0;
        #100;

        // ---- Test 2: Search for MD5("#") ----
        // "#" = 0x23 = digit value 3. With step=3, core 0 hits: 0,3,6,...
        // So digit[0]=3 is the second try (digit[0]=0 first, then +3=3)
        // MD5("#") = 01abfc750a0c942167651c40d088531d
        //   A = bswap(01abfc75) = 75fcab01
        //   B = bswap(0a0c9421) = 21940c0a
        //   C = bswap(67651c40) = 401c6567
        //   D = bswap(d088531d) = 1d5388d0
        target_hash = 128'h75fcab01_21940c0a_401c6567_1d5388d0;

        $display("");
        $display("Test 2: Searching for MD5(\"#\") with CORE_ID=0, step=3...");
        start = 1;
        @(posedge clk);
        start = 0;

        fork
            begin
                @(posedge match_found);
                $display("  Match found! key=0x%016h, keys_checked=%0d", match_key, keys_checked);
                if (match_key == 64'h2300000000000000) begin
                    $display("  PASS: Correct key found");
                    pass_count = pass_count + 1;
                end else begin
                    $display("  FAIL: Wrong key. Expected 0x2300000000000000, got 0x%016h", match_key);
                    fail_count = fail_count + 1;
                end
            end
            begin
                #500000;
                $display("  FAIL: Timeout - no match found");
                fail_count = fail_count + 1;
            end
        join_any
        disable fork;

        stop = 1;
        @(posedge clk);
        stop = 0;
        #100;

        // ---- Summary ----
        $display("");
        $display("==========================================");
        $display("  MD5 Crack Engine TB: %0d passed, %0d failed", pass_count, fail_count);
        $display("==========================================");
        if (fail_count > 0)
            $display("  *** FAILURES DETECTED ***");
        else
            $display("  All tests passed!");

        $finish;
    end

endmodule
