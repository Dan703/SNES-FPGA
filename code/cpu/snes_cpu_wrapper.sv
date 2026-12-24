`timescale 1ns / 1ps

module snes_cpu_wrapper (
    input  logic        clk_21m,       //SNES master clock
    input  logic        rst_n,         
    input  logic        enable,        //cache stall

    //cartridge ROM Interface (Bus A)
    output logic [23:0] ca,            //24-bit address bus
    output logic        romsel_n,      //cartridge ROM select
    output logic        cpurd_n,       //CPU read strobe
    output logic        cpuwr_n,       //CPU write strobe
    input  logic [7:0]  rom_di, 
    input  logic        sram_sel,       //read data from BRAM test ROM or DDR3 cache
    input  logic        dsp_sel,
    output logic [7:0]  cpu_do,        //write data from CPU

    //peripheral Interface (Bus B: $2100-$21FF)
    output logic [7:0]  pa,            //8-bit peripheral address
    output logic        pard_n,        //peripheral read strobe
    output logic        pawr_n,        //peripheral write strobe
    input  logic [7:0]  ppu_do,        //read data from PPU ($2100-$213F)
    input  logic [7:0]  apu_do,        //read data from APU ($2140-$217F)

    //video Sync, Clock Enables & Joypads
    input  logic        hblank,
    input  logic        vblank,
    output logic        sysclk,
    output logic        sysclkf_ce,
    output logic [1:0]  jpio67,
    input  logic [1:0]  joy1_di,
    input  logic [1:0]  joy2_di,
    output logic        joy_strb,
    output logic        joy1_clk,
    output logic        joy2_clk
);

    logic        ram_sel_n;
    logic [7:0]  wram_q;
    logic [7:0]  cpu_di;
    logic [7:0]  cpu_do_raw;       // SCPU's MDR register
    
    logic dma_a2b;                 // A-bus read + B-bus write
    logic dma_b2a;                 // B-bus read + A-bus write
    assign dma_a2b = ~cpurd_n & ~pawr_n;
    assign dma_b2a = ~pard_n  & ~cpuwr_n;
    assign cpu_do  = (dma_a2b | dma_b2a) ? cpu_di : cpu_do_raw;

    SCPU u_scpu (
        .CLK        (clk_21m),
        .RST_N      (rst_n),
        .ENABLE     (enable),

        //bus A
        .CA         (ca),
        .CPURD_N    (cpurd_n),
        .CPUWR_N    (cpuwr_n),
        .DI         (cpu_di),
        .DO         (cpu_do_raw),

        //bus B
        .PA         (pa),
        .PARD_N     (pard_n),
        .PAWR_N     (pawr_n),

        //Chip Selects
        .ROMSEL_N   (romsel_n),
        .RAMSEL_N   (ram_sel_n),

        //video Sync & Interrupts
        .HBLANK     (hblank),
        .VBLANK     (vblank),
        .IRQ_N      (1'b1),

        //joypads
        .JOY1_DI    (joy1_di),
        .JOY2_DI    (joy2_di),
        .JOY_STRB   (joy_strb),
        .JOY1_CLK   (joy1_clk),
        .JOY2_CLK   (joy2_clk),
        .JPIO67     (jpio67),
        .SNI_JOY    (),

        //clock & Refresh
        .SYSCLK     (sysclk),
        .SYSCLKF_CE (sysclkf_ce),
        .SYSCLKR_CE (),
        .REFRESH    (),

        .TURBO      (1'b0),
        .SS_BUSY    (1'b0),
        .DBG_CPU_EN (1'b1)
    );

    logic [16:0] wmadd;
    logic        wm_ce;
    logic        wm_data_sel;     // current Bus-B access is to $2180 (read or write)
    logic        wm_wr;           // and it is a write

    assign wm_ce       = sysclkf_ce & enable;
    assign wm_data_sel = (pa == 8'h80) & (~pawr_n | ~pard_n);
    assign wm_wr       = (pa == 8'h80) & ~pawr_n;

    always_ff @(posedge clk_21m or negedge rst_n) begin
        if (!rst_n) begin
            wmadd <= 17'd0;
        end else if (wm_ce) begin
            if (!pawr_n) begin
                case (pa)
                    8'h80:   wmadd <= wmadd + 17'd1;
                    8'h81:   wmadd[7:0]  <= cpu_do;
                    8'h82:   wmadd[15:8] <= cpu_do;
                    8'h83:   wmadd[16]   <= cpu_do[0];
                    default: ;
                endcase
            end else if (!pard_n && pa == 8'h80) begin
                wmadd <= wmadd + 17'd1;
            end
        end
    end

    //128 KB Work RAM (single port: Bus-A access, or the $2180 data port when that is being accessed)
    blk_mem_gen_2 u_wram (
        .clka  (clk_21m),
        .wea   ((~ram_sel_n & ~cpuwr_n) | wm_wr),
        .addra (wm_data_sel ? wmadd : ca[16:0]),
        .dina  (cpu_do),
        .douta (wram_q)
    );

    //Bus A & Bus B read multiplexer
    always_comb begin
        if (!pard_n) begin
            if (pa[7:6] == 2'b00) begin
                cpu_di = ppu_do;       //$2100-$213F: PPU registers
            end else if (pa[7:6] == 2'b01) begin
                cpu_di = apu_do;       //$2140-$217F: APU IPC mailbox
            end else if (pa == 8'h80) begin
                cpu_di = wram_q;       //$2180: WRAM data port
            end else begin
                cpu_di = 8'h00;
            end
        end else if (!romsel_n || sram_sel || dsp_sel) begin
            cpu_di = rom_di;           //cartridge ROM
        end else if (!ram_sel_n) begin
            cpu_di = wram_q;           //128 KB WRAM
        end else begin
            cpu_di = 8'h00;
        end
    end

endmodule