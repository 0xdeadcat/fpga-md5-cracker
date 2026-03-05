// MD5 FPGA Cracker
// Target: Zybo Z7-20 (XC7Z020), PS7 UART over USB
//
// 75 parallel MD5 crack engines, each doing raw MD5
// 67 cycles/key @ 80 MHz => ~1.19M keys/sec/core => ~89.6M keys/sec total
//
// UART Protocol:
//   0x02 - Set target hash (16 bytes, 128-bit MD5, MSB first)
//   0x03 - Stop
//   0x06 - Request status
//   0x07 - Start

module md5_cracker_top (
    // PS7 DDR interface
    inout [14:0] DDR_Addr,
    inout [2:0]  DDR_BankAddr,
    inout        DDR_CAS_n,
    inout        DDR_Clk_n,
    inout        DDR_Clk,
    inout        DDR_CKE,
    inout        DDR_CS_n,
    inout [3:0]  DDR_DM,
    inout [31:0] DDR_DQ,
    inout [3:0]  DDR_DQS_n,
    inout [3:0]  DDR_DQS,
    inout        DDR_ODT,
    inout        DDR_RAS_n,
    inout        DDR_DRSTB,
    inout        DDR_WEB,
    inout        DDR_VRN,
    inout        DDR_VRP,
    // PS7 MIO and system
    inout [53:0] MIO,
    inout        PS_SRSTB,
    inout        PS_CLK,
    inout        PS_PORB,
    // PL IO
    input        clk_125mhz,  // 125 MHz PL crystal
    input        rst_n,       // BTN0 active low
    output [3:0] led
);

    localparam NUM_CORES = 50;

    // =========================================
    // Clock: MMCM 125 MHz -> 80 MHz
    // VCO = 125 * 8 = 1000 MHz, CLKOUT0 = 1000/12.5 = 80 MHz
    // =========================================
    wire clk;
    wire mmcm_fb, clk_mmcm, mmcm_locked;

    MMCME2_BASE #(
        .CLKIN1_PERIOD   (8.000),
        .CLKFBOUT_MULT_F (8.000),   // VCO = 1000 MHz
        .CLKOUT0_DIVIDE_F(12.500),  // 1000/12.5 = 80 MHz
        .DIVCLK_DIVIDE   (1)
    ) u_mmcm (
        .CLKIN1  (clk_125mhz),
        .RST     (1'b0),
        .PWRDWN  (1'b0),
        .CLKFBIN (mmcm_fb),
        .CLKFBOUT(mmcm_fb),
        .CLKOUT0 (clk_mmcm),
        .LOCKED  (mmcm_locked)
    );

    BUFG u_clkbuf (.I(clk_mmcm), .O(clk));

    // =========================================
    // PS7 Block - UART via S_AXI_GP0
    // =========================================
    wire fclk_clk0_unused;
    wire fclk_reset_n;

    // AXI GP0 signals (PL master -> PS slave)
    wire [5:0]  gp0_awid, gp0_wid, gp0_arid;
    wire [31:0] gp0_awaddr, gp0_wdata, gp0_araddr;
    wire [3:0]  gp0_awlen, gp0_arlen;
    wire [2:0]  gp0_awsize, gp0_arsize;
    wire [1:0]  gp0_awburst, gp0_arburst;
    wire [1:0]  gp0_awlock, gp0_arlock;
    wire [3:0]  gp0_awcache, gp0_arcache;
    wire [2:0]  gp0_awprot, gp0_arprot;
    wire [3:0]  gp0_awqos, gp0_arqos;
    wire [3:0]  gp0_wstrb;
    wire        gp0_awvalid, gp0_awready;
    wire        gp0_wvalid, gp0_wready, gp0_wlast;
    wire [5:0]  gp0_bid, gp0_rid;
    wire [1:0]  gp0_bresp, gp0_rresp;
    wire        gp0_bvalid, gp0_bready;
    wire [31:0] gp0_rdata;
    wire        gp0_rvalid, gp0_rready, gp0_rlast;
    wire        gp0_arvalid, gp0_arready;

    ps7_0 u_ps7 (
        // DDR
        .DDR_Addr      (DDR_Addr),
        .DDR_BankAddr  (DDR_BankAddr),
        .DDR_CAS_n     (DDR_CAS_n),
        .DDR_Clk_n     (DDR_Clk_n),
        .DDR_Clk       (DDR_Clk),
        .DDR_CKE       (DDR_CKE),
        .DDR_CS_n      (DDR_CS_n),
        .DDR_DM        (DDR_DM),
        .DDR_DQ        (DDR_DQ),
        .DDR_DQS_n     (DDR_DQS_n),
        .DDR_DQS       (DDR_DQS),
        .DDR_ODT       (DDR_ODT),
        .DDR_RAS_n     (DDR_RAS_n),
        .DDR_DRSTB     (DDR_DRSTB),
        .DDR_WEB       (DDR_WEB),
        .DDR_VRN       (DDR_VRN),
        .DDR_VRP       (DDR_VRP),
        // MIO and system
        .MIO           (MIO),
        .PS_SRSTB      (PS_SRSTB),
        .PS_CLK        (PS_CLK),
        .PS_PORB       (PS_PORB),
        // Clock and reset (FCLK unused - we use MMCM)
        .FCLK_CLK0     (fclk_clk0_unused),
        .FCLK_RESET0_N (fclk_reset_n),
        // M_AXI_GP0 (PS as master - unused, tie off inputs)
        .M_AXI_GP0_ACLK    (clk),
        .M_AXI_GP0_ARREADY (1'b0),
        .M_AXI_GP0_AWREADY (1'b0),
        .M_AXI_GP0_BVALID  (1'b0),
        .M_AXI_GP0_RLAST   (1'b0),
        .M_AXI_GP0_RVALID  (1'b0),
        .M_AXI_GP0_WREADY  (1'b0),
        .M_AXI_GP0_BID     (12'd0),
        .M_AXI_GP0_RID     (12'd0),
        .M_AXI_GP0_BRESP   (2'b00),
        .M_AXI_GP0_RRESP   (2'b00),
        .M_AXI_GP0_RDATA   (32'd0),
        // S_AXI_GP0 (PL as master -> PS as slave)
        .S_AXI_GP0_ACLK    (clk),
        .S_AXI_GP0_AWID     (gp0_awid),
        .S_AXI_GP0_AWADDR   (gp0_awaddr),
        .S_AXI_GP0_AWLEN    (gp0_awlen),
        .S_AXI_GP0_AWSIZE   (gp0_awsize),
        .S_AXI_GP0_AWBURST  (gp0_awburst),
        .S_AXI_GP0_AWLOCK   (gp0_awlock),
        .S_AXI_GP0_AWCACHE  (gp0_awcache),
        .S_AXI_GP0_AWPROT   (gp0_awprot),
        .S_AXI_GP0_AWQOS    (gp0_awqos),
        .S_AXI_GP0_AWVALID  (gp0_awvalid),
        .S_AXI_GP0_AWREADY  (gp0_awready),
        .S_AXI_GP0_WID      (gp0_wid),
        .S_AXI_GP0_WDATA    (gp0_wdata),
        .S_AXI_GP0_WSTRB    (gp0_wstrb),
        .S_AXI_GP0_WLAST    (gp0_wlast),
        .S_AXI_GP0_WVALID   (gp0_wvalid),
        .S_AXI_GP0_WREADY   (gp0_wready),
        .S_AXI_GP0_BID      (gp0_bid),
        .S_AXI_GP0_BRESP    (gp0_bresp),
        .S_AXI_GP0_BVALID   (gp0_bvalid),
        .S_AXI_GP0_BREADY   (gp0_bready),
        .S_AXI_GP0_ARID     (gp0_arid),
        .S_AXI_GP0_ARADDR   (gp0_araddr),
        .S_AXI_GP0_ARLEN    (gp0_arlen),
        .S_AXI_GP0_ARSIZE   (gp0_arsize),
        .S_AXI_GP0_ARBURST  (gp0_arburst),
        .S_AXI_GP0_ARLOCK   (gp0_arlock),
        .S_AXI_GP0_ARCACHE  (gp0_arcache),
        .S_AXI_GP0_ARPROT   (gp0_arprot),
        .S_AXI_GP0_ARQOS    (gp0_arqos),
        .S_AXI_GP0_ARVALID  (gp0_arvalid),
        .S_AXI_GP0_ARREADY  (gp0_arready),
        .S_AXI_GP0_RID      (gp0_rid),
        .S_AXI_GP0_RDATA    (gp0_rdata),
        .S_AXI_GP0_RRESP    (gp0_rresp),
        .S_AXI_GP0_RLAST    (gp0_rlast),
        .S_AXI_GP0_RVALID   (gp0_rvalid),
        .S_AXI_GP0_RREADY   (gp0_rready)
    );

    // System reset: MMCM locked
    wire sys_rst_n = mmcm_locked;

    // Heartbeat counter for LED[0]
    reg [26:0] heartbeat_cnt;
    always @(posedge clk or negedge sys_rst_n) begin
        if (!sys_rst_n)
            heartbeat_cnt <= 27'd0;
        else
            heartbeat_cnt <= heartbeat_cnt + 27'd1;
    end

    // Status LEDs
    reg cracking_active;
    reg match_found_latch;
    reg uart_tx_active;

    assign led[0] = heartbeat_cnt[25];    // ~1.2 Hz heartbeat (80 MHz)
    assign led[1] = cracking_active;      // cracking in progress
    assign led[2] = match_found_latch;    // match found (latched)
    assign led[3] = uart_tx_active;       // UART TX active

    // =========================================
    // UART via PS7 AXI Bridge
    // =========================================
    wire [7:0] uart_rx_data;
    wire uart_rx_valid;
    wire uart_bridge_init_done;

    reg [7:0] uart_tx_data;
    reg uart_tx_valid;
    wire uart_tx_ready;

    axi_uart_bridge u_uart_bridge (
        .clk(clk),
        .rst_n(sys_rst_n),
        .rx_data(uart_rx_data),
        .rx_valid(uart_rx_valid),
        .tx_data(uart_tx_data),
        .tx_valid(uart_tx_valid),
        .tx_ready(uart_tx_ready),
        // AXI master -> PS7 S_AXI_GP0
        .m_axi_awid    (gp0_awid),
        .m_axi_awaddr  (gp0_awaddr),
        .m_axi_awlen   (gp0_awlen),
        .m_axi_awsize  (gp0_awsize),
        .m_axi_awburst (gp0_awburst),
        .m_axi_awlock  (gp0_awlock),
        .m_axi_awcache (gp0_awcache),
        .m_axi_awprot  (gp0_awprot),
        .m_axi_awqos   (gp0_awqos),
        .m_axi_awvalid (gp0_awvalid),
        .m_axi_awready (gp0_awready),
        .m_axi_wid     (gp0_wid),
        .m_axi_wdata   (gp0_wdata),
        .m_axi_wstrb   (gp0_wstrb),
        .m_axi_wlast   (gp0_wlast),
        .m_axi_wvalid  (gp0_wvalid),
        .m_axi_wready  (gp0_wready),
        .m_axi_bid     (gp0_bid),
        .m_axi_bresp   (gp0_bresp),
        .m_axi_bvalid  (gp0_bvalid),
        .m_axi_bready  (gp0_bready),
        .m_axi_arid    (gp0_arid),
        .m_axi_araddr  (gp0_araddr),
        .m_axi_arlen   (gp0_arlen),
        .m_axi_arsize  (gp0_arsize),
        .m_axi_arburst (gp0_arburst),
        .m_axi_arlock  (gp0_arlock),
        .m_axi_arcache (gp0_arcache),
        .m_axi_arprot  (gp0_arprot),
        .m_axi_arqos   (gp0_arqos),
        .m_axi_arvalid (gp0_arvalid),
        .m_axi_arready (gp0_arready),
        .m_axi_rid     (gp0_rid),
        .m_axi_rdata   (gp0_rdata),
        .m_axi_rresp   (gp0_rresp),
        .m_axi_rlast   (gp0_rlast),
        .m_axi_rvalid  (gp0_rvalid),
        .m_axi_rready  (gp0_rready),
        .init_done     (uart_bridge_init_done)
    );

    // =========================================
    // UART Command Parser
    // =========================================
    reg [1:0] cmd_state;
    reg [4:0] cmd_byte_cnt;

    localparam CMD_IDLE       = 2'd0;
    localparam CMD_SET_TARGET = 2'd1;

    reg [127:0] target_hash_reg;
    reg cmd_start;
    reg cmd_stop;
    reg cmd_status;
    reg stop_request;
    reg start_request;
    reg status_request;

    always @(posedge clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            cmd_state       <= CMD_IDLE;
            cmd_byte_cnt    <= 5'd0;
            target_hash_reg <= 128'd0;
            cmd_start       <= 1'b0;
            cmd_stop        <= 1'b0;
            cmd_status      <= 1'b0;
        end else begin
            cmd_start  <= 1'b0;
            cmd_stop   <= 1'b0;
            cmd_status <= 1'b0;

            if (uart_rx_valid) begin
                case (cmd_state)
                    CMD_IDLE: begin
                        case (uart_rx_data)
                            8'h02: begin cmd_state <= CMD_SET_TARGET; cmd_byte_cnt <= 5'd0; end
                            8'h03: cmd_stop   <= 1'b1;
                            8'h06: cmd_status <= 1'b1;
                            8'h07: cmd_start  <= 1'b1;
                            default: ;
                        endcase
                    end

                    CMD_SET_TARGET: begin
                        target_hash_reg <= {target_hash_reg[119:0], uart_rx_data};
                        cmd_byte_cnt <= cmd_byte_cnt + 5'd1;
                        if (cmd_byte_cnt == 5'd15) cmd_state <= CMD_IDLE;
                    end

                    default: cmd_state <= CMD_IDLE;
                endcase
            end
        end
    end

    // =========================================
    // MD5 Crack Engines
    // =========================================
    wire [NUM_CORES-1:0] core_match_found;
    wire [NUM_CORES-1:0] core_active;
    wire [63:0] core_match_key [0:NUM_CORES-1];
    wire [31:0] core_keys_checked [0:NUM_CORES-1];

    reg cores_start;
    reg cores_stop;

    genvar gi;
    generate
        for (gi = 0; gi < NUM_CORES; gi = gi + 1) begin : gen_cores
            md5_crack_engine #(.CORE_ID(gi)) u_engine (
                .clk          (clk),
                .rst_n        (sys_rst_n),
                .start        (cores_start),
                .stop         (cores_stop),
                .target_hash  (target_hash_reg),
                .step         (NUM_CORES),
                .match_found  (core_match_found[gi]),
                .match_key    (core_match_key[gi]),
                .active       (core_active[gi]),
                .keys_checked (core_keys_checked[gi])
            );
        end
    endgenerate

    // Total keys checked across all cores (registered to break timing path)
    reg [31:0] total_keys_checked;
    reg [31:0] total_keys_sum;
    integer ki;
    always @(*) begin
        total_keys_sum = 32'd0;
        for (ki = 0; ki < NUM_CORES; ki = ki + 1)
            total_keys_sum = total_keys_sum + core_keys_checked[ki];
    end
    always @(posedge clk) begin
        total_keys_checked <= total_keys_sum;
    end

    // =========================================
    // Match Arbitrator
    // =========================================
    reg [NUM_CORES-1:0] match_pending;
    reg [63:0] pending_key;

    always @(posedge clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            match_pending <= {NUM_CORES{1'b0}};
        end else begin
            match_pending <= match_pending | core_match_found;
            if (match_clear_valid)
                match_pending[match_clear_idx] <= 1'b0;
        end
    end

    reg [$clog2(NUM_CORES)-1:0] match_clear_idx;
    reg match_clear_valid;

    reg [$clog2(NUM_CORES)-1:0] pri_idx;
    reg pri_valid;
    integer pi;
    always @(*) begin
        pri_idx = 0;
        pri_valid = 1'b0;
        for (pi = NUM_CORES - 1; pi >= 0; pi = pi - 1) begin
            if (match_pending[pi]) begin
                pri_idx = pi[$clog2(NUM_CORES)-1:0];
                pri_valid = 1'b1;
            end
        end
    end

    // =========================================
    // Top-Level FSM
    // =========================================
    localparam TOP_BANNER    = 3'd0;
    localparam TOP_IDLE      = 3'd1;
    localparam TOP_RUNNING   = 3'd2;
    localparam TOP_STOPPED   = 3'd3;
    localparam TOP_TX_MATCH  = 3'd4;
    localparam TOP_TX_WAIT   = 3'd5;

    reg [2:0] top_state;

    reg [7:0] tx_buf [0:31];
    reg [4:0] tx_idx;
    reg [4:0] tx_len;
    reg [2:0] tx_return_state;

    function [7:0] hex_char;
        input [3:0] nibble;
        begin
            hex_char = (nibble < 4'd10) ? (8'h30 + {4'b0, nibble}) : (8'h61 + {4'b0, nibble} - 8'd10);
        end
    endfunction

    integer bi;

    always @(posedge clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            top_state <= TOP_BANNER;
            cracking_active <= 1'b0;
            match_found_latch <= 1'b0;
            uart_tx_active <= 1'b0;
            tx_idx <= 5'd0;
            tx_len <= 5'd0;
            tx_return_state <= TOP_IDLE;
            uart_tx_valid <= 1'b0;
            stop_request <= 1'b0;
            start_request <= 1'b0;
            status_request <= 1'b0;
            cores_start <= 1'b0;
            cores_stop <= 1'b0;
            match_clear_valid <= 1'b0;
            pending_key <= 64'd0;
        end else begin
            uart_tx_valid <= 1'b0;
            cores_start <= 1'b0;
            cores_stop <= 1'b0;
            match_clear_valid <= 1'b0;

            if (cmd_stop) stop_request <= 1'b1;
            if (cmd_start) start_request <= 1'b1;
            if (cmd_status) status_request <= 1'b1;

            case (top_state)
                TOP_BANNER: begin
                    if (uart_bridge_init_done) begin
                        tx_buf[0] <= "O";
                        tx_buf[1] <= "K";
                        tx_buf[2] <= 8'h0D;
                        tx_buf[3] <= 8'h0A;
                        tx_idx <= 5'd0;
                        tx_len <= 5'd4;
                        tx_return_state <= TOP_IDLE;
                        top_state <= TOP_TX_MATCH;
                    end
                end

                TOP_IDLE: begin
                    cracking_active <= 1'b0;
                    stop_request <= 1'b0;
                    if (start_request) begin
                        start_request <= 1'b0;
                        cores_start <= 1'b1;
                        cracking_active <= 1'b1;
                        top_state <= TOP_RUNNING;
                    end
                    else if (status_request) begin
                        status_request <= 1'b0;
                        tx_buf[0] <= "S"; tx_buf[1] <= "T"; tx_buf[2] <= "A";
                        tx_buf[3] <= "T"; tx_buf[4] <= "U"; tx_buf[5] <= "S";
                        tx_buf[6] <= ":";
                        for (bi = 0; bi < 4; bi = bi + 1) begin
                            tx_buf[7 + bi*2]     <= hex_char(total_keys_checked[31 - bi*8 -: 4]);
                            tx_buf[7 + bi*2 + 1] <= hex_char(total_keys_checked[31 - bi*8 - 4 -: 4]);
                        end
                        tx_buf[15] <= 8'h0D;
                        tx_buf[16] <= 8'h0A;
                        tx_idx <= 5'd0;
                        tx_len <= 5'd17;
                        tx_return_state <= TOP_IDLE;
                        top_state <= TOP_TX_MATCH;
                    end
                end

                TOP_RUNNING: begin
                    cracking_active <= 1'b1;

                    if (stop_request) begin
                        stop_request <= 1'b0;
                        cores_stop <= 1'b1;
                        top_state <= TOP_STOPPED;
                    end
                    else if (pri_valid) begin
                        match_found_latch <= 1'b1;
                        pending_key <= core_match_key[pri_idx];
                        match_clear_idx <= pri_idx;
                        match_clear_valid <= 1'b1;

                        // "FOUND:" + 16 hex chars (64-bit key) + \r\n = 24 bytes
                        tx_buf[0] <= "F"; tx_buf[1] <= "O"; tx_buf[2] <= "U";
                        tx_buf[3] <= "N"; tx_buf[4] <= "D"; tx_buf[5] <= ":";
                        for (bi = 0; bi < 8; bi = bi + 1) begin
                            tx_buf[6 + bi*2]     <= hex_char(core_match_key[pri_idx][63 - bi*8 -: 4]);
                            tx_buf[6 + bi*2 + 1] <= hex_char(core_match_key[pri_idx][63 - bi*8 - 4 -: 4]);
                        end
                        tx_buf[22] <= 8'h0D;
                        tx_buf[23] <= 8'h0A;
                        tx_idx <= 5'd0;
                        tx_len <= 5'd24;
                        tx_return_state <= TOP_RUNNING;
                        top_state <= TOP_TX_MATCH;
                    end
                    else if (status_request) begin
                        status_request <= 1'b0;
                        tx_buf[0] <= "S"; tx_buf[1] <= "T"; tx_buf[2] <= "A";
                        tx_buf[3] <= "T"; tx_buf[4] <= "U"; tx_buf[5] <= "S";
                        tx_buf[6] <= ":";
                        for (bi = 0; bi < 4; bi = bi + 1) begin
                            tx_buf[7 + bi*2]     <= hex_char(total_keys_checked[31 - bi*8 -: 4]);
                            tx_buf[7 + bi*2 + 1] <= hex_char(total_keys_checked[31 - bi*8 - 4 -: 4]);
                        end
                        tx_buf[15] <= 8'h0D;
                        tx_buf[16] <= 8'h0A;
                        tx_idx <= 5'd0;
                        tx_len <= 5'd17;
                        tx_return_state <= TOP_RUNNING;
                        top_state <= TOP_TX_MATCH;
                    end
                end

                TOP_STOPPED: begin
                    cracking_active <= 1'b0;
                    match_found_latch <= 1'b0;
                    stop_request <= 1'b0;
                    if (start_request) begin
                        start_request <= 1'b0;
                        cores_start <= 1'b1;
                        cracking_active <= 1'b1;
                        top_state <= TOP_RUNNING;
                    end
                    else if (status_request) begin
                        status_request <= 1'b0;
                        tx_buf[0] <= "S"; tx_buf[1] <= "T"; tx_buf[2] <= "A";
                        tx_buf[3] <= "T"; tx_buf[4] <= "U"; tx_buf[5] <= "S";
                        tx_buf[6] <= ":";
                        for (bi = 0; bi < 4; bi = bi + 1) begin
                            tx_buf[7 + bi*2]     <= hex_char(total_keys_checked[31 - bi*8 -: 4]);
                            tx_buf[7 + bi*2 + 1] <= hex_char(total_keys_checked[31 - bi*8 - 4 -: 4]);
                        end
                        tx_buf[15] <= 8'h0D;
                        tx_buf[16] <= 8'h0A;
                        tx_idx <= 5'd0;
                        tx_len <= 5'd17;
                        tx_return_state <= TOP_STOPPED;
                        top_state <= TOP_TX_MATCH;
                    end
                end

                TOP_TX_MATCH: begin
                    uart_tx_active <= 1'b1;
                    if (uart_tx_ready) begin
                        uart_tx_data <= tx_buf[tx_idx];
                        uart_tx_valid <= 1'b1;
                        top_state <= TOP_TX_WAIT;
                    end
                end

                TOP_TX_WAIT: begin
                    if (uart_tx_ready) begin
                        if (tx_idx == tx_len - 5'd1) begin
                            uart_tx_active <= 1'b0;
                            top_state <= tx_return_state;
                        end else begin
                            tx_idx <= tx_idx + 5'd1;
                            top_state <= TOP_TX_MATCH;
                        end
                    end
                end

                default: top_state <= TOP_BANNER;
            endcase
        end
    end

endmodule
