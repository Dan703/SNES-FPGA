module snes_ppu_wrapper (
    input  logic        clk_21m,       // 21.477 MHz SNES master clock
    input  logic        rst_n,         // Active-low reset (combined with PLL locked)
    input  logic        sysclk_ce,     // CPU bus clock enable (1'b1 for standalone test)
    input  logic [4:0]  bg_en,         // layer enables {OBJ, BG4, BG3, BG2, BG1}; 1 = layer visible
    input  logic        enable,        // 0 = pause the PPU (its counters and pipeline freeze); used by the frame lock

    // SNES CPU B-Bus Register Interface ($2100-$213F)
    input  logic [7:0]  pa,            // Peripheral address bus
    input  logic        pard_n,        // Active-low read strobe
    input  logic        pawr_n,        // Active-low write strobe
    input  logic [7:0]  di,            // Data from CPU to PPU
    output logic [7:0]  do_bus,        // Data from PPU to CPU
    input  logic        extlatch,      // Joypad/lightgun latch (tie to 1'b1 if unused)

    // Video Output to HDMI / Upscaler
    output logic [7:0]  r,
    output logic [7:0]  g,
    output logic [7:0]  b,
    output logic        hsync,
    output logic        vsync,
    output logic        video_de,      // Combined horizontal + vertical active display enable
    output logic        dotclk,
    output logic        hblank,
    output logic        vblank
);

    // Internal VRAM interconnect
    logic [15:0] vram_addra, vram_addrb;
    logic [7:0]  vram_dai, vram_dbi, vram_dao, vram_dbo;
    logic        vram_wra_n, vram_wrb_n, vram_rd_n;
    logic [23:0] color_out;
    logic        hde, vde;

    // 64KB VRAM A (32KB x 8-bit)
    blk_mem_gen_0 u_vram_a (
        .clka  (clk_21m),
        .wea   (~vram_wra_n),
        .addra (vram_addra[14:0]),
        .dina  (vram_dao),
        .douta (vram_dai)
    );

    // 64KB VRAM B (32KB x 8-bit)
    blk_mem_gen_0 u_vram_b (
        .clka  (clk_21m),
        .wea   (~vram_wrb_n),
        .addra (vram_addrb[14:0]),
        .dina  (vram_dbo),
        .douta (vram_dbi)
    );

    // MiSTer SNES PPU Core
    SPPU u_ppu (
        .RST_N        (rst_n),
        .CLK          (clk_21m),
        .ENABLE       (enable),
        .PA           (pa),
        .PARD_N       (pard_n),
        .PAWR_N       (pawr_n),
        .DI           (di),
        .DO           (do_bus),
        .SYSCLK_CE    (sysclk_ce),
        .VRAM_ADDRA   (vram_addra),
        .VRAM_ADDRB   (vram_addrb),
        .VRAM_DAI     (vram_dai),
        .VRAM_DBI     (vram_dbi),
        .VRAM_DAO     (vram_dao),
        .VRAM_DBO     (vram_dbo),
        .VRAM_WRA_N   (vram_wra_n),
        .VRAM_WRB_N   (vram_wrb_n),
        .VRAM_RD_N    (vram_rd_n),
        .EXTLATCH     (extlatch),
        .PAL          (1'b0),          // NTSC timing (262 lines, ~60 Hz)
        .BLEND        (1'b0),
        .HIGH_RES     (),
        .DOTCLK       (dotclk),
        .HBLANK       (hblank),
        .VBLANK       (vblank),
        .COLOR_OUT    (color_out),     // [23:16]=B, [15:8]=G, [7:0]=R
        .X_OUT        (),
        .Y_OUT        (),
        .FRAME_OUT    (),
        .V224         (),
        .FIELD_OUT    (),
        .INTERLACE    (),
        .HSYNC        (hsync),
        .VSYNC        (vsync),
        .HDE          (hde),
        .VDE          (vde),
        .HVCNT_ATZERO (),
        .BG_EN        (bg_en),         // layer enables {OBJ, BG4, BG3, BG2, BG1}
        .SS_A         (8'h00),
        .SS_DO        ()
    );

    // unpack bgr4 into r, g, b
    assign r        = color_out[7:0];
    assign g        = color_out[15:8];
    assign b        = color_out[23:16];
    assign video_de = hde & vde;

endmodule