`timescale 1ns / 1ps

module snes_emulator_top (
    //urbana board signals and debugging signals
    input logic clk_100mhz,    
    input logic [3:0] btn,           
    input logic [15:0] sw,            
    output logic [15:0] led,           
    output logic [7:0] hex_segA,
    output logic [3:0] hex_gridA,

    //stereo audio signals
    output logic audio_l_out,
    output logic audio_r_out,

    //HDMI TMDS signals
    output logic hdmi_tmds_clk_n,
    output logic hdmi_tmds_clk_p,
    output logic [2:0] hdmi_tmds_data_n,
    output logic [2:0] hdmi_tmds_data_p,

    //SPI flash (game cartridge ROMs) signals
    output logic flash_cs_n,
    output logic flash_mosi,
    input logic flash_miso,
    output logic flash_reset_n,  //flash RESET# - driven high
    output logic flash_wp_n,     //DQ2/WP# - held high (1-bit SPI mode)
    output logic flash_hold_n,   //DQ3/HOLD# - held high (1-bit SPI mode)

    //physical SNES controller signals (pin1 = latch, pin2 = clock, pin3 = data, pin5 = GND, pin6 = 3V3)
    output logic pad_latch,
    output logic pad_clk,
    input logic pad_data,

    //DDR3 SDRAM signals
    inout logic [15:0] ddr3_dq,
    inout logic [1:0] ddr3_dqs_n,
    inout logic [1:0] ddr3_dqs_p,
    output logic [12:0] ddr3_addr,
    output logic [2:0] ddr3_ba,
    output logic ddr3_ras_n,
    output logic ddr3_cas_n,
    output logic ddr3_we_n,
    output logic ddr3_reset_n,
    output logic [0:0] ddr3_ck_p,
    output logic [0:0] ddr3_ck_n,
    output logic [0:0] ddr3_cke,
    output logic [1:0] ddr3_dm,
    output logic [0:0] ddr3_odt
);

    /*
    
    CLOCK & RESET LOGIC
    
    */
    logic clk_100mhz_buf;  //shared buffered 100 MHz input clock
    logic clk_21m477;      //SNES master clock (~21.477 MHz)
    logic clk_cpu;         //clk_21m477 with the clock STOPPED while the ROM cache is fetching from flash (CPU + DMA + WRAM only)
    logic clk_25m175;      //HDMI 640x480 pixel clock (1x)
    logic clk_125m875;     //HDMI TMDS serializer clock (5x pixel clock)
    logic clk_200m;        //reference clock into the MIG chip
    logic clk_102m5;       //102.5 MHz from clk_wiz_0 (clk_out5) -> MIG sys_clk_i
    logic pll_locked;
    logic mig_clk_locked;

    logic rst_n;
    logic boot_done;
    logic init_calib_complete;

    logic clk_100m;        // 100 MHz, clocks the flash reader
    logic flash_ready;
    logic [23:0] miss_count;
    logic [23:0] flash_id;
    logic [15:0] first_vec;
    logic [15:0] flash_flags;
    logic [15:0] cache_status;
    logic [15:0] last_fill_off, last_fill_head;

    logic [23:0] flash_base;
    logic [21:0] rom_mask;
    logic game_hirom, game_sram2k;

    logic joy_latch;
    logic joy_clk;
    logic joy1_data;

    //DSP-1 enable for extra DSP-1 coprocessor (required for mario-kart)
    logic game_has_dsp1;
    logic dsp_sel;
    
    //stall SNES CPU/PPU/APU whenever the ROM cache is waiting on the flash
    logic cache_stall;
    logic [7:0]  mem_di;
    logic sys_enable;
    
    logic gl_hold = 1'b0;    //frame lock: CPU + PPU are held still at the start of a frame until the HDMI frame catches up
    assign sys_enable = ~cache_stall & ~gl_hold; //enable system when cache is not stalling and frame is not locked

    (* ASYNC_REG = "TRUE" *) logic ddr_ready_s0 = 1'b0, ddr_ready_s1 = 1'b0;
    always_ff @(posedge clk_21m477) begin
        ddr_ready_s0 <= boot_done; // change to boot_done once loader is added
        ddr_ready_s1 <= ddr_ready_s0;
    end
    assign rst_n = ~btn[0] & pll_locked & ddr_ready_s1;

    IBUF clk_100mhz_ibuf (
        .I (clk_100mhz),
        .O (clk_100mhz_buf)
    );

    BUFG clk_100m_bufg (
        .I (clk_100mhz_buf),
        .O (clk_100m)
    );

    clk_wiz_0 master_clocks (
        .clk_in1  (clk_100mhz_buf),
        .reset    (1'b0),
        .clk_out1 (clk_21m477),
        .clk_out2 (clk_25m175),
        .clk_out3 (clk_200m),
        .clk_out4 (clk_125m875), 
        .locked   (pll_locked)
    );

    //need separate clocking wizard for MIG clock to get exact frequency
    clk_wiz_1 mig_clocks (
        .clk_in1  (clk_100mhz_buf),
        .reset    (1'b0),
        .clk_out1 (clk_102m5),
        .locked   (mig_clk_locked)
    );

    BUFGCE u_cpu_clk_gate (
        .I  (clk_21m477),
        .CE (sys_enable | ~rst_n),
        .O  (clk_cpu)
    );

    (* ASYNC_REG = "TRUE" *) logic btn0_pix_s0 = 1'b0, btn0_pix_s1 = 1'b0;
    logic [3:0] hdmi_rst_cnt = 4'd0;
    logic       hdmi_rst;

    always_ff @(posedge clk_25m175 or negedge pll_locked) begin
        if (!pll_locked) begin
            btn0_pix_s0  <= 1'b1;
            btn0_pix_s1  <= 1'b1;
            hdmi_rst_cnt <= 4'd0;
        end else begin
            btn0_pix_s0 <= btn[0];
            btn0_pix_s1 <= btn0_pix_s0;
            if (btn0_pix_s1) begin
                hdmi_rst_cnt <= 4'd0;
            end else if (hdmi_rst_cnt != 4'hF) begin
                hdmi_rst_cnt <= hdmi_rst_cnt + 4'd1;
            end
        end
    end
    assign hdmi_rst = (hdmi_rst_cnt != 4'hF);

    /*

    BUS A (CARTRIDGE ROM & WRAM) - address decode and caching live in snes_memory_wrapper

    */
    logic [23:0] ca;
    logic [7:0] cpu_do;
    logic cpurd_n, cpuwr_n;
    logic romsel_n;
    logic sram_sel;       //cartridge SRAM selected (driven by snes_memory_wrapper, read by snes_cpu_wrapper)

    /*

    BUS B (PPU & APU) & SYNC INTERCONNECT

    */
    logic [7:0] pa;
    logic pard_n, pawr_n;
    logic [7:0] ppu_do, apu_do;

    logic sysclk, sysclkf_ce;
    logic [1:0] jpio67;
    logic ppu_hblank, ppu_vblank;
    logic ppu_dotclk, ppu_hsync, ppu_vsync;

    logic [7:0] ppu_r, ppu_g, ppu_b;
    logic ppu_de;

    logic signed [15:0] dsp_pcm_l, dsp_pcm_r;

    /*

    SNES CPU INSTANTIATION

    */
    snes_cpu_wrapper snes_cpu (
        .clk_21m (clk_cpu),       
        .rst_n (rst_n),
        .enable (1'b1),           

        .ca (ca),
        .romsel_n (romsel_n),
        .cpurd_n (cpurd_n),
        .cpuwr_n (cpuwr_n),
        .rom_di (mem_di),
        .cpu_do (cpu_do),
        .sram_sel (sram_sel),
        .dsp_sel (dsp_sel),

        .pa (pa),
        .pard_n (pard_n),
        .pawr_n (pawr_n),
        .ppu_do (ppu_do),
        .apu_do (apu_do),

        .hblank (ppu_hblank),
        .vblank (ppu_vblank),
        .sysclk (sysclk),
        .sysclkf_ce (sysclkf_ce),
        .jpio67 (jpio67),
        .joy1_di ({1'b1, joy1_data}),
        .joy2_di (2'b11),
        .joy_strb (joy_latch),
        .joy1_clk (joy_clk),
        .joy2_clk ()            //unused
    );

    /*

    SNES PPU INSTANTIATION

    */
    snes_ppu_wrapper snes_ppu (
        .clk_21m (clk_21m477),
        .rst_n (rst_n),
        .sysclk_ce (sysclkf_ce & sys_enable),
        .bg_en (5'b11111),      //tie background enable to high to always enable layers
        .enable (~gl_hold),     //ppu off when frame is locked
        .pa (pa),
        .pard_n (pard_n),
        .pawr_n (pawr_n),
        .di (cpu_do),
        .do_bus (ppu_do),
        .extlatch (jpio67[1]),
        .r (ppu_r),
        .g (ppu_g),
        .b (ppu_b),
        .hsync (ppu_hsync),
        .vsync (ppu_vsync),
        .video_de (ppu_de),
        .dotclk (ppu_dotclk),
        .hblank (ppu_hblank),
        .vblank (ppu_vblank)
    );

    /*

    VIDEO LINE BUFFER & HDMI OUTPUT

    */
    logic [9:0] hdmi_hc, hdmi_vc;
    logic hdmi_hsync, hdmi_vsync, hdmi_vde;
    logic [7:0] hdmi_r, hdmi_g, hdmi_b;
    logic hdmi_tick;       //toggles once per HDMI frame

    vga_controller vga_sync_gen (
        .pixel_clk (clk_25m175),
        .reset (hdmi_rst),
        .hs (hdmi_hsync),
        .vs (hdmi_vsync),
        .active_nblank (hdmi_vde),
        .drawX (hdmi_hc),
        .drawY (hdmi_vc),
        .frame_tick (hdmi_tick)
    );


    (* ASYNC_REG = "TRUE" *) logic tick_s1 = 1'b0, tick_s2 = 1'b0;
    logic tick_seen = 1'b0;
    logic vbl_prev  = 1'b0;

    always_ff @(posedge clk_21m477) begin
        tick_s1  <= hdmi_tick;
        tick_s2  <= tick_s1;
        vbl_prev <= ppu_vblank;
        if (!rst_n) begin
            gl_hold   <= 1'b0;
            tick_seen <= tick_s2;
        end else if (gl_hold) begin
            if (tick_s2 != tick_seen) begin
                gl_hold   <= 1'b0;
                tick_seen <= tick_s2;
            end
        end else if (vbl_prev && !ppu_vblank) begin
            if (tick_s2 != tick_seen) tick_seen <= tick_s2;    //the tick already came: the SNES frame was the longer one
            else                      gl_hold   <= 1'b1;       //otherwise wait for it
        end
    end

    snes_line_buffer video_scaler (
        .wr_clk (clk_21m477),
        .wr_rst (~rst_n),
        .ppu_dotclk (ppu_dotclk),
        .ppu_de (ppu_de),
        .ppu_hsync (ppu_hsync),
        .ppu_vsync (ppu_vsync),
        .ppu_r (ppu_r),
        .ppu_g (ppu_g),
        .ppu_b (ppu_b),
        .rd_clk (clk_25m175),
        .hdmi_hc (hdmi_hc),
        .hdmi_vc (hdmi_vc),
        .out_r (hdmi_r),
        .out_g (hdmi_g),
        .out_b (hdmi_b)
    );

    hdmi_tx_0 vga_to_hdmi (
        .pix_clk (clk_25m175),
        .pix_clkx5 (clk_125m875),
        .pix_clk_locked (pll_locked),
        .rst (hdmi_rst),
        .red (hdmi_r),
        .green (hdmi_g),
        .blue (hdmi_b),
        .hsync (hdmi_hsync),
        .vsync (hdmi_vsync),
        .vde (hdmi_vde),
        .TMDS_CLK_P (hdmi_tmds_clk_p),
        .TMDS_CLK_N (hdmi_tmds_clk_n),
        .TMDS_DATA_P (hdmi_tmds_data_p),
        .TMDS_DATA_N (hdmi_tmds_data_n)
    );

    /*
    AUDIO SYSTEM
    */
    logic apu_cs_n;
    assign apu_cs_n = ~(pa[7:6] == 2'b01); //active-low for $2140-$217F

    snes_apu_wrapper snes_apu (
        .clk_21m (clk_21m477),
        .rst_n (rst_n),
        .sysclkf_ce (sysclkf_ce & sys_enable),

        .cpu_addr (pa[1:0]),
        .cpu_rd_n (pard_n),
        .cpu_wr_n (pawr_n),
        .cpu_cs_n (apu_cs_n),
        .cpu_di (cpu_do),
        .cpu_do (apu_do),

        .audio_l (dsp_pcm_l),
        .audio_r (dsp_pcm_r),
        .audio_sample_ce ()
    );

    //first-order delta sigma modulator
    urbana_audio_dac audio_out (
        .clk_21m (clk_21m477),
        .rst (~rst_n),
        .pcm_l (dsp_pcm_l),
        .pcm_r (dsp_pcm_r),
        .audio_l_out (audio_l_out),
        .audio_r_out (audio_r_out)
    );

    /*

    MIG7 Series DDR3 Controller 

    */
    logic clk_ui;          //MIG output user clock (~82 MHz at 4:1 ratio)
    logic ui_rst;          //MIG active-high synchronous reset

    (* ASYNC_REG = "TRUE" *) logic btn0_ui_s0 = 1'b0, btn0_ui_s1 = 1'b0;
    always_ff @(posedge clk_ui) begin
        btn0_ui_s0 <= btn[0];
        btn0_ui_s1 <= btn0_ui_s0;
    end

    logic [26:0] mig_app_addr;
    logic [2:0] mig_app_cmd;
    logic mig_app_en;
    logic mig_app_rdy;
    logic [127:0] mig_app_wdf_data;
    logic mig_app_wdf_end;
    logic [15:0] mig_app_wdf_mask;
    logic mig_app_wdf_wren;
    logic mig_app_wdf_rdy;
    logic [127:0] mig_app_rd_data;
    logic mig_app_rd_data_end;
    logic mig_app_rd_data_valid;

    logic [26:0] cache_app_addr, load_app_addr;
    logic [2:0] cache_app_cmd, load_app_cmd;
    logic cache_app_en, load_app_en;
    logic [127:0] load_app_wdf_data;
    logic load_app_wdf_end;
    logic load_app_wdf_wren;

    assign mig_app_addr = boot_done ? cache_app_addr : load_app_addr;
    assign mig_app_cmd = boot_done ? cache_app_cmd : load_app_cmd;
    assign mig_app_en = boot_done ? cache_app_en : load_app_en;
    assign mig_app_wdf_data = load_app_wdf_data;
    assign mig_app_wdf_wren = boot_done ? 1'b0 : load_app_wdf_wren;
    assign mig_app_wdf_end = boot_done ? 1'b0 : load_app_wdf_end;
    assign mig_app_wdf_mask = 16'h0000;

    assign flash_reset_n = 1'b1;
    assign flash_wp_n = 1'b1;
    assign flash_hold_n = 1'b1;

    logic boot_flash_req;
    logic [21:0] boot_flash_off;
    logic [127:0] boot_flash_data;
    logic boot_flash_ack;
    logic [21:0] boot_flash_ack_off;

    snes_flash_reader u_flash_reader (
        .clk (clk_100m),
        .req (boot_flash_req),
        .line_off (boot_flash_off),
        .rom_base (flash_base),
        .line_data (boot_flash_data),
        .ack (boot_flash_ack),
        .ack_off (boot_flash_ack_off),
        .ready (flash_ready),
        .flash_id (flash_id),
        .flash_state (),            //unused
        .flash_flags (flash_flags),
        .flash_cs_n (flash_cs_n),
        .flash_mosi (flash_mosi),
        .flash_miso (flash_miso)
    );

    snes_rom_loader u_rom_loader (
        .clk_ui (clk_ui),
        .ui_rst (ui_rst | btn0_ui_s1),
        .init_calib_complete (init_calib_complete),
        .flash_ready (flash_ready),
        .rom_mask (rom_mask),
        .boot_done (boot_done),

        .flash_req (boot_flash_req),
        .flash_line_off (boot_flash_off),
        .flash_line_data (boot_flash_data),
        .flash_ack (boot_flash_ack),
        .flash_ack_off (boot_flash_ack_off),

        .app_addr (load_app_addr),
        .app_cmd (load_app_cmd),
        .app_en (load_app_en),
        .app_rdy (~boot_done & mig_app_rdy),
        .app_wdf_data (load_app_wdf_data),
        .app_wdf_wren (load_app_wdf_wren),
        .app_wdf_end (load_app_wdf_end),
        .app_wdf_rdy (~boot_done & mig_app_wdf_rdy)
    );

    mig_7series_0 u_mig_ddr3 (
        //physical DDR3 interface
        .ddr3_addr (ddr3_addr),
        .ddr3_ba (ddr3_ba),
        .ddr3_cas_n (ddr3_cas_n),
        .ddr3_ck_n (ddr3_ck_n),
        .ddr3_ck_p (ddr3_ck_p),
        .ddr3_cke (ddr3_cke),
        .ddr3_ras_n (ddr3_ras_n),
        .ddr3_reset_n (ddr3_reset_n),
        .ddr3_we_n (ddr3_we_n),
        .ddr3_dq (ddr3_dq),
        .ddr3_dqs_n (ddr3_dqs_n),
        .ddr3_dqs_p (ddr3_dqs_p),
        .ddr3_dm (ddr3_dm),
        .ddr3_odt (ddr3_odt),
        //app user interface
        .app_addr (mig_app_addr),
        .app_cmd (mig_app_cmd),
        .app_en (mig_app_en),
        .app_wdf_data (mig_app_wdf_data),
        .app_wdf_end (mig_app_wdf_end),
        .app_wdf_mask (mig_app_wdf_mask),
        .app_wdf_wren (mig_app_wdf_wren),
        .app_rd_data (mig_app_rd_data),
        .app_rd_data_end (mig_app_rd_data_end),
        .app_rd_data_valid (mig_app_rd_data_valid),
        .app_rdy (mig_app_rdy),
        .app_wdf_rdy (mig_app_wdf_rdy),
        .app_sr_req (1'b0),
        .app_ref_req (1'b0),
        .app_zq_req (1'b0),
        .app_sr_active (),
        .app_ref_ack (),
        .app_zq_ack (),
        //MIG clocks & Resets
        .ui_clk              (clk_ui),
        .ui_clk_sync_rst     (ui_rst),
        .init_calib_complete (init_calib_complete),
        .sys_clk_i           (clk_102m5),
        .clk_ref_i           (clk_200m),
        .sys_rst             (pll_locked & mig_clk_locked)
    );

    snes_memory_wrapper u_mem_wrapper (
        .clk_21m (clk_21m477),
        .rst_n (rst_n),
        .clk_ui (clk_ui),
        .ui_rst (ui_rst | btn0_ui_s1),
        .init_calib_complete (init_calib_complete),
        .app_addr (cache_app_addr),
        .app_cmd (cache_app_cmd),
        .app_en (cache_app_en),
        .app_rdy (boot_done & mig_app_rdy),
        .app_rd_data (mig_app_rd_data),
        .app_rd_data_valid (boot_done & mig_app_rd_data_valid),
        .ca (ca),
        .romsel_n (romsel_n),
        .cpurd_n (cpurd_n),
        .cpuwr_n (cpuwr_n),
        .cpu_do (cpu_do),
        .mem_di (mem_di),
        .sram_sel (sram_sel),
        .hirom (game_hirom),
        .sram2k (game_sram2k),
        .rom_mask (rom_mask),
        .cache_stall (cache_stall),
        .dsp_sel (dsp_sel),
        .miss_count (miss_count),
        .flash_ready (),
        .flash_id (),
        .flash_flags (),
        .cache_status (cache_status),
        .first_vec (first_vec),
        .last_fill_off (last_fill_off),
        .last_fill_head (last_fill_head),
        .has_dsp1 (game_has_dsp1)
    );

    //game selector
    game_table u_game_table (
        .sel (sw[5:3]),
        .base (flash_base),
        .rom_mask (rom_mask),
        .hirom (game_hirom),
        .sram2k (game_sram2k),
        .has_dsp1 (game_has_dsp1)
    );

    /*
    
    physical SNES controller

    */
    logic [15:0] pad1_state;
    logic [15:0] pad1_shift;
    logic joy_clk_prev;

    logic [18:0] poll_cnt = '0;
    logic        poll_trig = 1'b0;
    always_ff @(posedge clk_21m477) begin
        if (poll_cnt == 19'd357953) begin
            poll_cnt  <= '0;
            poll_trig <= 1'b1;
        end else begin
            poll_cnt  <= poll_cnt + 19'd1;
            poll_trig <= 1'b0;
        end
    end

    logic [15:0] pad_real;
    joypad_shift_reg pad_reader (
        .clk (clk_21m477),
        .rst_n (pll_locked),
        .poll_trig (poll_trig),
        .joy_latch (pad_latch),
        .joy_clk (pad_clk),
        .joy_data (pad_data),
        .buttons (pad_real)
    );

    //the three on-board buttons stay as a backup for B / Y / Start
    assign pad1_state = {
        4'b0000,
        pad_real[11:4],
        pad_real[3] | btn[3],   //start
        pad_real[2],            //select
        pad_real[1] | btn[2],   //Y
        pad_real[0] | btn[1]    //B
    };

    always_ff @(posedge clk_21m477 or negedge rst_n) begin
        if (!rst_n) begin
            pad1_shift   <= 16'hFFFF;
            joy_clk_prev <= 1'b1;
        end else begin
            joy_clk_prev <= joy_clk;
            if (joy_latch) begin
                //active-low serial data
                pad1_shift <= ~pad1_state;
            end else if (!joy_clk_prev && joy_clk) begin
                //shift next bit on rising edge of JOY1_CLK
                pad1_shift <= {1'b0, pad1_shift[15:1]};
            end
        end
    end

    assign joy1_data = pad1_shift[0];

    /*
    
    DEBUGGING

    */
    logic [7:0] debug_out_reg;

    always_ff @(posedge clk_21m477) begin
        if (!rst_n) begin
            debug_out_reg <= 8'h00;
        end else if (!cpuwr_n && (ca == 24'h7E0014)) begin   //SMW frame counter ($14)
            debug_out_reg <= cpu_do;
        end
    end

    //show the game fps on the 7-segment display (right-hand two digits; left-hand two stay 0) ----
    logic [3:0] fps_digits [4];
    assign fps_digits[0] = 4'b0;
    assign fps_digits[1] = 4'b0;
    assign fps_digits[2] = 4'd0;
    assign fps_digits[3] = 4'd0;
    hex_driver u_hex (
        .clk      (clk_21m477),
        .reset    (~rst_n),
        .in       (fps_digits),
        .hex_seg  (hex_segA),
        .hex_grid (hex_gridA)
    );

    //last ROM byte the CPU actually received (shows whether flash data is arriving)
    logic [7:0] last_rom_byte;
    always_ff @(posedge clk_21m477) begin
        if (!romsel_n && !cpurd_n && !cache_stall) last_rom_byte <= mem_di;
    end

    logic [15:0] flash_dbg;
    always_comb begin
        case (sw[12:11])
            2'b00: flash_dbg = first_vec;
            2'b01: flash_dbg = flash_id[23:8];
            2'b10: flash_dbg = {8'h00, flash_id[7:0]};
            default: flash_dbg = flash_flags;   // {line_reads_done[7:0], timeouts[7:0]}
        endcase
    end

    logic [15:0] fill_dbg;
    always_comb begin
        case (sw[12:11])
            2'b00: fill_dbg = last_fill_off;
            2'b01: fill_dbg = last_fill_head;
            2'b10: fill_dbg = ca[23:8];
            default: fill_dbg = miss_count[15:0];
        endcase
    end

    assign led = (sw[13] & sw[10] & sw[15]) ? cache_status
    : (sw[13] & sw[10]) ? fill_dbg
        : sw[13] ? flash_dbg
            : sw[15] ? {flash_ready, pll_locked, miss_count[23:10]}
                : sw[14] ? {flash_ready, pll_locked, 6'b000000, last_rom_byte}
                    : sw[0]  ? {flash_ready, pll_locked, ca[13:0]}
                         : {flash_ready, pll_locked, init_calib_complete, boot_done, mig_clk_locked, 3'b000, debug_out_reg};       

endmodule