`timescale 1ns / 1ps

module snes_flash_reader #(
    parameter bit          ID_REFRESH     = 1'b0         // 1 = re-read the JEDEC ID when idle (debug only)
)(
    input  logic         clk,            // 100 MHz (AXI + SPI reference clock)
    input  logic         req,            // request LEVEL from the 21 MHz domain: held high until ack is seen
    input  logic [21:0]  line_off,       // ROM byte offset of the line, 16-byte aligned
    input  logic [23:0]  rom_base,
    output logic [127:0] line_data,
    output logic         ack,            // ack LEVEL: high once line_data/ack_off are valid; held until req drops
    output logic [21:0]  ack_off,        // ROM offset of the line that line_data holds (valid while ack is high)
    output logic         ready,          // high once the first JEDEC ID read has completed
    output logic [23:0]  flash_id,       // debug: last JEDEC ID read (expect 20 BA 18)
    output logic [7:0]   flash_state,    // debug: {pending, axi_engine_state[1:0], sequencer_state[4:0]}
    output logic [15:0]  flash_flags,    // debug: {line_reads_done[7:0], timeouts[7:0]}

    output logic         flash_cs_n,
    output logic         flash_mosi,
    input  logic         flash_miso
);

    // ---------------- request synchronizer (21 MHz -> 100 MHz) ----------------
    (* ASYNC_REG = "TRUE" *) logic req_s0 = 1'b0;
    (* ASYNC_REG = "TRUE" *) logic req_s1 = 1'b0;
    always_ff @(posedge clk) begin
        req_s0 <= req;
        req_s1 <= req_s0;
    end
    logic ack_lvl = 1'b0;
    logic [21:0] ack_off_r = 22'd0;
    assign ack     = ack_lvl;
    assign ack_off = ack_off_r;

    // ---------------- AXI Quad SPI IP ----------------
    logic [6:0]  awaddr = 7'd0, araddr = 7'd0;
    logic [31:0] wdata  = 32'd0;
    logic        awvalid = 1'b0, wvalid = 1'b0, arvalid = 1'b0;
    wire         awready, wready, bvalid, arready, rvalid;
    wire  [31:0] rdata;
    wire         aresetn;
    wire         io0_o, io0_t, io1_o, io1_t, io1_i;
    wire  [0:0]  ss_o, ss_t;

    assign io1_i      = flash_miso;
    assign flash_mosi = io0_o;
    assign flash_cs_n = ss_o[0];

    axi_quad_spi_0 u_spi (
        .ext_spi_clk   (clk),
        .s_axi_aclk    (clk),
        .s_axi_aresetn (aresetn),
        .s_axi_awaddr  (awaddr),
        .s_axi_awvalid (awvalid),
        .s_axi_awready (awready),
        .s_axi_wdata   (wdata),
        .s_axi_wstrb   (4'hF),
        .s_axi_wvalid  (wvalid),
        .s_axi_wready  (wready),
        .s_axi_bresp   (),
        .s_axi_bvalid  (bvalid),
        .s_axi_bready  (1'b1),
        .s_axi_araddr  (araddr),
        .s_axi_arvalid (arvalid),
        .s_axi_arready (arready),
        .s_axi_rdata   (rdata),
        .s_axi_rresp   (),
        .s_axi_rvalid  (rvalid),
        .s_axi_rready  (1'b1),
        .io0_i         (1'b0),
        .io0_o         (io0_o),
        .io0_t         (io0_t),
        .io1_i         (io1_i),
        .io1_o         (io1_o),
        .io1_t         (io1_t),
        .ss_i          (1'b1),
        .ss_o          (ss_o),
        .ss_t          (ss_t),
        .cfgclk        (),
        .cfgmclk       (),
        .eos           (),
        .preq          (),
        .ip2intc_irpt  ()
    );

    // ---------------- AXI4-Lite single-access engine ----------------
    typedef enum logic [1:0] { A_IDLE, A_W, A_R } ax_t;
    ax_t ax = A_IDLE;
    logic        ax_go = 1'b0, ax_wr = 1'b0, ax_done = 1'b0;
    logic [6:0]  ax_addr = 7'd0;
    logic [31:0] ax_wdata = 32'd0, ax_rdata = 32'd0;

    always_ff @(posedge clk) begin
        ax_done <= 1'b0;
        case (ax)
            A_IDLE: if (ax_go) begin
                if (ax_wr) begin
                    awaddr <= ax_addr; wdata <= ax_wdata;
                    awvalid <= 1'b1; wvalid <= 1'b1; ax <= A_W;
                end else begin
                    araddr <= ax_addr; arvalid <= 1'b1; ax <= A_R;
                end
            end
            A_W: begin
                if (awready) awvalid <= 1'b0;
                if (wready)  wvalid  <= 1'b0;
                if (bvalid)  begin ax <= A_IDLE; ax_done <= 1'b1; end
            end
            A_R: begin
                if (arready) arvalid <= 1'b0;
                if (rvalid)  begin ax_rdata <= rdata; ax <= A_IDLE; ax_done <= 1'b1; end
            end
            default: ax <= A_IDLE;
        endcase
    end

    // ---------------- sequencer ----------------
    typedef enum logic [4:0] {
        Q_PWR, Q_SRR, Q_SRR2, Q_CR, Q_BOOT, Q_IDLE, Q_START, Q_TXB, Q_POLL, Q_CHK,
        Q_RXB, Q_RXS, Q_CL1, Q_CL2, Q_FIN, Q_AX, Q_DLY
    } q_t;
    q_t sq = Q_PWR, nxt = Q_PWR;

    localparam logic K_READ = 1'b0, K_ID = 1'b1;
    logic         kind = K_ID;
    logic [4:0]   ntx = 5'd4, txi = 5'd0, rxi = 5'd0;
    logic [21:0]  line_off_l = 22'd0;
    logic [20:0]  wcnt = 21'd0, idle_cnt = 21'd0;
    logic [6:0]   rst_cnt = 7'd0;
    logic [11:0]  poll_cnt = 12'd0;
    logic [127:0] line_sr = 128'd0;
    logic [23:0]  id_sr = 24'd0, id_lat = 24'd0;
    logic [7:0]   id_count = 8'd0;
    logic         boot_done = 1'b0;
    logic [7:0]   rd_count = 8'd0, to_cnt = 8'd0;

    assign aresetn     = (sq != Q_PWR);
    assign line_data   = line_sr;
    assign ready       = boot_done;
    assign flash_id    = id_lat;
    assign flash_flags = {rd_count, to_cnt};
    assign flash_state = {req_s1, ax[1:0], sq[4:0]};

    (* ASYNC_REG = "TRUE" *) logic [23:0] base_s0 = '0, base_s1 = '0;

    always_ff @(posedge clk) begin 
        base_s0 <= rom_base; base_s1 <= base_s0; 
    end

    wire [23:0] addr_l = base_s1 + {2'b00, line_off_l};    
    logic [7:0] txbyte;
    
    always_comb begin
        if (kind == K_ID) txbyte = (txi == 5'd0) ? 8'h9F : 8'h00;
        else case (txi)
            5'd0:    txbyte = 8'h0B;
            5'd1:    txbyte = addr_l[23:16];
            5'd2:    txbyte = addr_l[15:8];
            5'd3:    txbyte = addr_l[7:0];
            default: txbyte = 8'h00;
        endcase
    end

`define AX_WR(A, D, N) begin ax_go <= 1'b1; ax_wr <= 1'b1; ax_addr <= (A); ax_wdata <= (D); nxt <= (N); sq <= Q_AX; end
`define AX_RD(A, N)    begin ax_go <= 1'b1; ax_wr <= 1'b0; ax_addr <= (A); nxt <= (N); sq <= Q_AX; end
`define DLY(C, N)      begin wcnt <= (C); nxt <= (N); sq <= Q_DLY; end

    always_ff @(posedge clk) begin
        ax_go <= 1'b0;

        case (sq)
            Q_PWR: begin                                   // hold the IP in reset, then ~10 ms for the flash
                rst_cnt <= rst_cnt + 7'd1;
                if (rst_cnt == 7'd100) `DLY(21'd1_000_000, Q_SRR)
            end
            Q_SRR:  `AX_WR(7'h40, 32'h0000000A, Q_SRR2)    // software reset of the IP
            Q_SRR2: `DLY(21'd200, Q_CR)
            // SPICR: inhibit | manual SS | master | SPE | reset both FIFOs
            Q_CR:   `AX_WR(7'h60, 32'h000001E6, Q_BOOT)
            Q_BOOT: begin kind <= K_ID; ntx <= 5'd4; sq <= Q_START; end

            Q_IDLE: begin
                idle_cnt <= idle_cnt + 21'd1;
                if (ack_lvl) begin
                    if (!req_s1) ack_lvl <= 1'b0;          // requester saw the ack and dropped req
                end else if (req_s1) begin
                    line_off_l <= line_off;
                    kind       <= K_READ;
                    ntx        <= 5'd21;
                    sq         <= Q_START;
                end else if (ID_REFRESH && idle_cnt == 21'd1_000_000) begin   // periodic ID refresh (debug)
                    kind <= K_ID; ntx <= 5'd4; sq <= Q_START;
                end
            end

            Q_START: begin                                 // select the flash (SPISSR bit0 = 0)
                txi <= 5'd0; rxi <= 5'd0; poll_cnt <= 12'd0;
                `AX_WR(7'h70, 32'hFFFFFFFE, Q_TXB)
            end
            Q_TXB: begin                                   // push all bytes, then un-inhibit the master
                if (txi < ntx) begin
                    txi <= txi + 5'd1;
                    `AX_WR(7'h68, {24'd0, txbyte}, Q_TXB)
                end else
                    `AX_WR(7'h60, 32'h00000086, Q_POLL)
            end
            Q_POLL: `AX_RD(7'h78, Q_CHK)                   // RX FIFO occupancy minus one
            Q_CHK: begin
                if (ax_rdata[7:0] == ({3'b000, ntx} - 8'd1)) sq <= Q_RXB;
                else if (poll_cnt == 12'hFFF) begin to_cnt <= (to_cnt == 8'hFF) ? to_cnt : to_cnt + 8'd1; sq <= Q_CL1; end
                else begin poll_cnt <= poll_cnt + 12'd1; sq <= Q_POLL; end
            end
            Q_RXB: if (rxi < ntx) `AX_RD(7'h6C, Q_RXS) else sq <= Q_CL1;
            Q_RXS: begin
                if (kind == K_ID) begin
                    if (rxi >= 5'd1) id_sr <= {id_sr[15:0], ax_rdata[7:0]};
                end else begin
                    if (rxi >= 5'd5) line_sr <= {ax_rdata[7:0], line_sr[127:8]};
                end
                rxi <= rxi + 5'd1;
                sq  <= Q_RXB;
            end
            Q_CL1: `AX_WR(7'h70, 32'hFFFFFFFF, Q_CL2)      // deselect
            Q_CL2: `AX_WR(7'h60, 32'h000001E6, Q_FIN)      // inhibit again + flush FIFOs
            Q_FIN: begin
                idle_cnt <= 21'd0;
                if (kind == K_ID) begin
                    id_lat    <= id_sr;
                    id_count  <= (id_count == 8'hFF) ? id_count : id_count + 8'd1;
                    boot_done <= 1'b1;
                end else begin
                    ack_lvl     <= 1'b1;
                    ack_off_r   <= line_off_l;
                    rd_count    <= (rd_count == 8'hFF) ? rd_count : rd_count + 8'd1;
                end
                sq <= Q_IDLE;
            end

            Q_AX:  if (ax_done) sq <= nxt;
            Q_DLY: if (wcnt == 21'd0) sq <= nxt; else wcnt <= wcnt - 21'd1;
            default: sq <= Q_PWR;
        endcase
    end

endmodule