// AXI UART Bridge - PL AXI master to PS7 UART0 via S_AXI_GP0
// Configures UART0 registers and SLCR (clock, MIO) - NO PLL reconfiguration
// Relies on boot ROM / JTAG init for IO PLL setup

module axi_uart_bridge (
    input         clk,
    input         rst_n,

    // PL-side UART interface
    output reg [7:0] rx_data,
    output reg       rx_valid,
    input      [7:0] tx_data,
    input            tx_valid,
    output           tx_ready,

    // AXI3 Master Port (connects to PS7 S_AXI_GP0)
    output     [5:0]  m_axi_awid,
    output reg [31:0] m_axi_awaddr,
    output     [3:0]  m_axi_awlen,
    output     [2:0]  m_axi_awsize,
    output     [1:0]  m_axi_awburst,
    output     [1:0]  m_axi_awlock,
    output     [3:0]  m_axi_awcache,
    output     [2:0]  m_axi_awprot,
    output     [3:0]  m_axi_awqos,
    output reg        m_axi_awvalid,
    input             m_axi_awready,
    output     [5:0]  m_axi_wid,
    output reg [31:0] m_axi_wdata,
    output     [3:0]  m_axi_wstrb,
    output            m_axi_wlast,
    output reg        m_axi_wvalid,
    input             m_axi_wready,
    input      [5:0]  m_axi_bid,
    input      [1:0]  m_axi_bresp,
    input             m_axi_bvalid,
    output reg        m_axi_bready,
    output     [5:0]  m_axi_arid,
    output reg [31:0] m_axi_araddr,
    output     [3:0]  m_axi_arlen,
    output     [2:0]  m_axi_arsize,
    output     [1:0]  m_axi_arburst,
    output     [1:0]  m_axi_arlock,
    output     [3:0]  m_axi_arcache,
    output     [2:0]  m_axi_arprot,
    output     [3:0]  m_axi_arqos,
    output reg        m_axi_arvalid,
    input             m_axi_arready,
    input      [5:0]  m_axi_rid,
    input      [31:0] m_axi_rdata,
    input      [1:0]  m_axi_rresp,
    input             m_axi_rlast,
    input             m_axi_rvalid,
    output reg        m_axi_rready,

    output reg        init_done
);

    // Fixed AXI3 signals
    assign m_axi_awid    = 6'd0;
    assign m_axi_awlen   = 4'd0;
    assign m_axi_awsize  = 3'b010;
    assign m_axi_awburst = 2'b00;
    assign m_axi_awlock  = 2'b00;
    assign m_axi_awcache = 4'b0000;
    assign m_axi_awprot  = 3'b000;
    assign m_axi_awqos   = 4'b0000;
    assign m_axi_wid     = 6'd0;
    assign m_axi_wstrb   = 4'b1111;
    assign m_axi_wlast   = 1'b1;
    assign m_axi_arid    = 6'd0;
    assign m_axi_arlen   = 4'd0;
    assign m_axi_arsize  = 3'b010;
    assign m_axi_arburst = 2'b00;
    assign m_axi_arlock  = 2'b00;
    assign m_axi_arcache = 4'b0000;
    assign m_axi_arprot  = 3'b000;
    assign m_axi_arqos   = 4'b0000;

    // Register addresses
    localparam SLCR_UNLOCK    = 32'hF800_0008;
    localparam SLCR_LOCK      = 32'hF800_0004;
    localparam UART_CLK_CTRL  = 32'hF800_0154;
    localparam MIO_PIN_48     = 32'hF800_07C0;
    localparam MIO_PIN_49     = 32'hF800_07C4;
    localparam UART_CR        = 32'hE000_1000;  // UART1 (MIO48/49)
    localparam UART_MR        = 32'hE000_1004;
    localparam UART_BAUDGEN   = 32'hE000_1018;
    localparam UART_SR        = 32'hE000_102C;
    localparam UART_FIFO      = 32'hE000_1030;
    localparam UART_BAUDDIV   = 32'hE000_1034;

    localparam SR_REMPTY = 1;
    localparam SR_TFUL   = 4;

    // Init: UART1 controller config + test char
    // SLCR (PLL, clock divider, MIO) is configured by program.tcl or FSBL
    localparam INIT_STEPS = 7;

    // States
    localparam S_WAIT      = 4'd0;
    localparam S_INIT      = 4'd1;
    localparam S_INIT_NEXT = 4'd2;
    localparam S_WR_ADDR   = 4'd3;
    localparam S_WR_DATA   = 4'd4;
    localparam S_WR_RESP   = 4'd5;
    localparam S_RD_ADDR   = 4'd6;
    localparam S_RD_DATA   = 4'd7;
    localparam S_POLL      = 4'd8;
    localparam S_CHECK     = 4'd9;
    localparam S_RX_OUT    = 4'd10;
    localparam S_TX_WR     = 4'd11;

    reg [3:0]  state, return_state;
    reg [15:0] wait_cnt;
    reg [3:0]  init_step;
    reg [31:0] axi_rdata_r;
    reg        tx_pending;
    reg [7:0]  tx_buf;
    reg [11:0] axi_timeout;

    assign tx_ready = init_done & ~tx_pending;

    // TX data latch
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_pending <= 1'b0;
            tx_buf <= 8'd0;
        end else begin
            if (tx_valid & tx_ready) begin
                tx_buf <= tx_data;
                tx_pending <= 1'b1;
            end else if (state == S_TX_WR) begin
                tx_pending <= 1'b0;
            end
        end
    end

    // Init table: UART1 controller registers only
    // SLCR (clock, MIO) is already configured by program.tcl (JTAG) or FSBL (QSPI)
    reg [31:0] init_addr, init_data;
    always @(*) begin
        case (init_step)
            // UART CR: reset TX + RX paths (self-clearing bits)
            4'd0:  begin init_addr = UART_CR;         init_data = 32'h0000_0003; end
            // UART CR: disable TX + RX
            4'd1:  begin init_addr = UART_CR;         init_data = 32'h0000_0028; end
            // UART MR: 8N1 normal mode
            4'd2:  begin init_addr = UART_MR;         init_data = 32'h0000_0020; end
            // UART BAUDGEN: CD=62 (100MHz / (62*14) = 115207 baud)
            4'd3:  begin init_addr = UART_BAUDGEN;    init_data = 32'h0000_003E; end
            // UART BAUDDIV: BDIV=13 (divisor = BDIV+1 = 14)
            4'd4:  begin init_addr = UART_BAUDDIV;    init_data = 32'h0000_000D; end
            // UART CR: enable TX + RX (bit 2=TX_EN, bit 4=TX_DIS=0, bit 6=RX_EN, bit 1=RX_DIS=0)
            4'd5:  begin init_addr = UART_CR;         init_data = 32'h0000_0054; end
            // Test: write "!" to UART FIFO
            4'd6:  begin init_addr = UART_FIFO;       init_data = 32'h0000_0021; end
            default: begin init_addr = 32'd0;         init_data = 32'd0;         end
        endcase
    end

    // Main state machine
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_WAIT;
            return_state <= S_WAIT;
            wait_cnt <= 16'd0;
            init_step <= 4'd0;
            init_done <= 1'b0;
            rx_data <= 8'd0;
            rx_valid <= 1'b0;
            axi_rdata_r <= 32'd0;
            axi_timeout <= 12'd0;
            m_axi_awaddr <= 32'd0;
            m_axi_awvalid <= 1'b0;
            m_axi_wdata <= 32'd0;
            m_axi_wvalid <= 1'b0;
            m_axi_bready <= 1'b0;
            m_axi_araddr <= 32'd0;
            m_axi_arvalid <= 1'b0;
            m_axi_rready <= 1'b0;
        end else begin
            rx_valid <= 1'b0;

            case (state)
                // Wait after reset for PS7 to stabilize
                S_WAIT: begin
                    wait_cnt <= wait_cnt + 16'd1;
                    if (wait_cnt == 16'hFFFF) begin
                        init_step <= 4'd0;
                        state <= S_INIT;
                    end
                end

                // Init sequence dispatcher
                S_INIT: begin
                    if (init_step == INIT_STEPS) begin
                        init_done <= 1'b1;
                        state <= S_POLL;
                    end else begin
                        m_axi_awaddr <= init_addr;
                        m_axi_wdata <= init_data;
                        return_state <= S_INIT_NEXT;
                        state <= S_WR_ADDR;
                        axi_timeout <= 12'd0;
                    end
                end

                S_INIT_NEXT: begin
                    init_step <= init_step + 4'd1;
                    state <= S_INIT;
                end

                // AXI Write: Address phase (with timeout)
                S_WR_ADDR: begin
                    m_axi_awvalid <= 1'b1;
                    axi_timeout <= axi_timeout + 12'd1;
                    if ((m_axi_awvalid & m_axi_awready) | axi_timeout[11]) begin
                        m_axi_awvalid <= 1'b0;
                        state <= S_WR_DATA;
                        axi_timeout <= 12'd0;
                    end
                end

                // AXI Write: Data phase (with timeout)
                S_WR_DATA: begin
                    m_axi_wvalid <= 1'b1;
                    axi_timeout <= axi_timeout + 12'd1;
                    if ((m_axi_wvalid & m_axi_wready) | axi_timeout[11]) begin
                        m_axi_wvalid <= 1'b0;
                        state <= S_WR_RESP;
                        axi_timeout <= 12'd0;
                    end
                end

                // AXI Write: Response phase (with timeout)
                S_WR_RESP: begin
                    m_axi_bready <= 1'b1;
                    axi_timeout <= axi_timeout + 12'd1;
                    if ((m_axi_bvalid & m_axi_bready) | axi_timeout[11]) begin
                        m_axi_bready <= 1'b0;
                        state <= return_state;
                        axi_timeout <= 12'd0;
                    end
                end

                // AXI Read: Address phase (with timeout)
                S_RD_ADDR: begin
                    m_axi_arvalid <= 1'b1;
                    axi_timeout <= axi_timeout + 12'd1;
                    if ((m_axi_arvalid & m_axi_arready) | axi_timeout[11]) begin
                        m_axi_arvalid <= 1'b0;
                        state <= S_RD_DATA;
                        axi_timeout <= 12'd0;
                    end
                end

                // AXI Read: Data phase (with timeout)
                S_RD_DATA: begin
                    m_axi_rready <= 1'b1;
                    axi_timeout <= axi_timeout + 12'd1;
                    if ((m_axi_rvalid & m_axi_rready) | axi_timeout[11]) begin
                        m_axi_rready <= 1'b0;
                        axi_rdata_r <= m_axi_rdata;
                        state <= return_state;
                        axi_timeout <= 12'd0;
                    end
                end

                // Poll UART status register
                S_POLL: begin
                    m_axi_araddr <= UART_SR;
                    return_state <= S_CHECK;
                    state <= S_RD_ADDR;
                    axi_timeout <= 12'd0;
                end

                // Check SR: RX first, then TX
                S_CHECK: begin
                    if (!axi_rdata_r[SR_REMPTY]) begin
                        m_axi_araddr <= UART_FIFO;
                        return_state <= S_RX_OUT;
                        state <= S_RD_ADDR;
                        axi_timeout <= 12'd0;
                    end else if (tx_pending & !axi_rdata_r[SR_TFUL]) begin
                        state <= S_TX_WR;
                    end else begin
                        state <= S_POLL;
                    end
                end

                S_RX_OUT: begin
                    rx_data <= axi_rdata_r[7:0];
                    rx_valid <= 1'b1;
                    state <= S_POLL;
                end

                S_TX_WR: begin
                    m_axi_awaddr <= UART_FIFO;
                    m_axi_wdata <= {24'd0, tx_buf};
                    return_state <= S_POLL;
                    state <= S_WR_ADDR;
                    axi_timeout <= 12'd0;
                end

                default: state <= S_WAIT;
            endcase
        end
    end

endmodule
