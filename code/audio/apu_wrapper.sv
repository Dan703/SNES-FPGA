`timescale 1ns / 1ps

module snes_apu_wrapper (
    input  logic        clk_21m,        // 21.477 MHz SNES master clock
    input  logic        rst_n,          // Active-low reset (combined with PLL locked)
    input  logic        sysclkf_ce,     // From SCPU.SYSCLKF_CE

    // SNES CPU B-Bus I/O Ports ($2140-$2143)
    input  logic [1:0]  cpu_addr,       // PA[1:0] selecting port 0..3
    input  logic        cpu_rd_n,       // Active-low read strobe (PARD_N)
    input  logic        cpu_wr_n,       // Active-low write strobe (PAWR_N)
    input  logic        cpu_cs_n,       // Active-low chip select (PA[7:6] == 2'b01)
    input  logic [7:0]  cpu_di,         // Data from 65C816 CPU to APU
    output logic [7:0]  cpu_do,         // Data from APU to 65C816 CPU

    // Stereo Audio Output
    output logic signed [15:0] audio_l,
    output logic signed [15:0] audio_r,
    output logic               audio_sample_ce // 32 kHz sample strobe (SND_RDY)
);

    // DSP <-> SMP clock enables & unified bus
    logic        smp_ce;
    logic        smp_en_r, smp_en_f;
    logic [15:0] smp_a;
    logic [7:0]  smp_di, smp_do;
    logic        smp_we;

    // 64 KB ARAM bus (arbitrated internally by DSP)
    logic [15:0] ram_a;
    logic [7:0]  ram_d, ram_q;
    logic        ram_ce_n, ram_oe_n, ram_we_n;

    // 64 KB Unified Audio RAM (65536 x 8-bit Single-Port BRAM)
    blk_mem_gen_1 u_aram (
        .clka  (clk_21m),
        .ena   (~ram_ce_n),
        .wea   (~ram_we_n),
        .addra (ram_a),
        .dina  (ram_d),
        .douta (ram_q)
    );

    // MiSTer SMP (SPC700 + Timers + IPL Boot ROM + CPU I/O Ports)
    SMP u_smp (
        .CLK        (clk_21m),
        .RST_N      (rst_n),
        .CE         (smp_ce),
        .EN_R       (smp_en_r),
        .EN_F       (smp_en_f),
        .SYSCLKF_CE (sysclkf_ce),

        // Unified Bus to DSP
        .A          (smp_a),
        .DI         (smp_di),
        .DO         (smp_do),
        .WE         (smp_we),

        // 65C816 CPU Interface ($2140-$2143)
        .PA         (cpu_addr),
        .PARD_N     (cpu_rd_n),
        .PAWR_N     (cpu_wr_n),
        .CPU_DI     (cpu_di),
        .CPU_DO     (cpu_do),
        .CS         (~cpu_cs_n),
        .CS_N       (cpu_cs_n),

        .SPC_S0     (),

        // Unused SPC player & savestate tie-offs
        .IO_ADDR    (17'd0),
        .IO_DAT     (16'd0),
        .IO_WR      (1'b0),
        .SS_ADDR    (8'd0),
        .SS_WR      (1'b0),
        .SS_DI      (8'd0),
        .SS_DO      ()
    );

    // MiSTer S-DSP (8-Channel BRR Decoder, Gaussian Interp, ADSR, FIR Echo)
    DSP u_dsp (
        .CLK         (clk_21m),
        .RST_N       (rst_n),
        .ENABLE      (1'b1),
        .PAL         (1'b0),
        .FREQ        (1'b0),            // 0 = Real SNES 32.04 kHz, 1 = 32.00 kHz

        // SMP Interface
        .SMP_EN_F    (smp_en_f),
        .SMP_EN_R    (smp_en_r),
        .SMP_A       (smp_a),
        .SMP_DO      (smp_do),
        .SMP_DI      (smp_di),
        .SMP_WE      (smp_we),
        .SMP_CE      (smp_ce),

        // 64 KB ARAM Interface
        .RAM_A       (ram_a),
        .RAM_D       (ram_d),
        .RAM_Q       (ram_q),
        .RAM_CE_N    (ram_ce_n),
        .RAM_OE_N    (ram_oe_n),
        .RAM_WE_N    (ram_we_n),

        // Unused serial I2S outputs
        .LRCK        (),
        .BCK         (),
        .SDAT        (),

        // Unused SPC player & savestate tie-offs
        .IO_ADDR     (17'd0),
        .IO_DAT      (16'd0),
        .IO_WR       (1'b0),
        .SS_ADDR     (9'd0),
        .SS_REGS_SEL (1'b0),
        .SS_WR       (1'b0),
        .SS_DI       (8'd0),
        .SS_DO       (),

        // 16-bit Stereo PCM Output
        .AUDIO_L     (audio_l),
        .AUDIO_R     (audio_r),
        .SND_RDY     (audio_sample_ce)
    );

endmodule