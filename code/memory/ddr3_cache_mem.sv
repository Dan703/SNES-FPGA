`timescale 1ns / 1ps

module snes_memory_wrapper #(
    parameter int CACHE_LINES = 512            //power of two, 16 bytes per line
)(
    input logic clk_21m,        //21.477 MHz SNES domain
    input logic clk_ui,         //MIG controller clock
    input logic ui_rst,         //MIG reset (active high)
    input logic init_calib_complete,
    input logic rst_n,
    input logic has_dsp1,

    //data signals with top-level
    input logic [23:0] ca,             //24-bit 65C816 address
    input logic romsel_n,              //active-low cartridge ROM select
    input logic cpurd_n,  
    input logic cpuwr_n,
    input logic [7:0] cpu_do,
    input logic hirom,
    output logic sram_sel,
    input logic sram2k,
    input logic [21:0] rom_mask,
    output logic dsp_sel,
    
    //active-low CPU read strobe
    output logic [7:0] mem_di,         //ROM byte back to the CPU
    output logic cache_stall,          //high = freeze SNES core (sys_enable = ~cache_stall & dl_locked)

    //MIG controller signals
    output logic [26:0] app_addr,
    output logic [2:0] app_cmd,
    output logic app_en,
    input logic app_rdy,
    input logic [127:0] app_rd_data,
    input logic app_rd_data_valid,

    //debug stuff
    output logic [23:0] miss_count,    
    output logic flash_ready,    
    output logic [23:0] flash_id,       
    output logic [15:0] cache_status,   
    output logic [15:0] flash_flags,   
    output logic [15:0] first_vec,     
    output logic [15:0] last_fill_off,  
    output logic [15:0] last_fill_head   //debug: first 2 bytes of the last line fetche

);

    localparam int OFF_W = 4;                          //z6-byte lines
    localparam int INDEX_W = $clog2(CACHE_LINES);
    localparam int ROM_W = 22;                         //4 MB LoROM window
    localparam int TAG_W = ROM_W - OFF_W - INDEX_W;

    //(LoROM: bank[6:0] and addr[14:0] -> linear ROM offset)
    logic [ROM_W-1:0] rom_off;
    logic rom_req;
    logic [INDEX_W-1:0] req_index;
    logic [TAG_W-1:0] req_tag;
    logic [OFF_W-1:0] req_off;
    logic [7:0] sram_q;
    logic [12:0] sram_addr;
    logic dsp_ce;
    logic [7:0] dsp_do;
    logic [21:0] ce_acc = '0;


    assign rom_off = (hirom ? {ca[21:16], ca[15:0]} : {ca[22:16], ca[14:0]}) & rom_mask;  //choosing rom offset whether its lowrom or hirom; bits being checked
    assign rom_req = ~romsel_n & ~cpurd_n & ~sram_sel & ~dsp_sel;
    assign req_index = rom_off[OFF_W +: INDEX_W];      // offset stuff
    assign req_tag = rom_off[OFF_W + INDEX_W +: TAG_W];
    assign req_off = rom_off[OFF_W-1:0];
    assign sram_addr = ca[12:0] & (sram2k ? 13'h07FF : 13'h1FFF); //& operation with cartridge bits to load between 2ksram and 8ksram
    assign sram_sel = hirom ? (ca[22:21] == 2'b01 && ca[15:13] == 3'b011) : (ca[23:20] == 4'h7 && ca[19:16] <= 4'hD && !ca[15]);  //selecting sram bits for lorom and hirom, once again multiplexer needed

    //DSP-1 stuff
    logic dsp_a0;
    assign dsp_sel = has_dsp1 & (hirom ? 
    (ca[22:21] == 2'b00 && ca[15:13] == 3'b011)   //00-1F/80-9F:6000-7FFF
    : (ca[22:21] == 2'b01 && ca[15]));            //20-3F/A0-BF:8000-FFFF

    assign dsp_a0 = hirom ? ca[12] : ca[14];

    always_ff @(posedge clk_21m) begin
        if(ce_acc + 22'd760000 >= 22'd2147727) begin
            ce_acc <= ce_acc + 22'd760000 - 22'd2147727;
            dsp_ce <= 1'b1;
        end else begin
            ce_acc <= ce_acc + 22'd760000;
            dsp_ce <= 1'b0;
        end 
    end

    DSPn u_dsp1 (
        .CLK (clk_21m),
        .CE (dsp_ce),
        .RST_N (rst_n),
        .ENABLE (1'b1),
        .A0 (dsp_a0),       
        .DI (cpu_do),
        .DO (dsp_do),
        .CS_N (~dsp_sel),
        .RD_N (cpurd_n),
        .WR_N (cpuwr_n)
    );

    (* ram_style = "block" *) logic [7:0] sram [0:8191];   //8k block ram for save slots

    always_ff @(posedge clk_21m) begin      //flip-flop for handling sram writes and reads
        if(sram_sel & !cpuwr_n) begin
            sram[sram_addr[12:0]] <= cpu_do;
        end    
        sram_q <= sram[sram_addr[12:0]];
    end

    /*

    CACHE STORAGE

    */
    (* ram_style = "distributed" *) logic [127:0] line_mem [0:CACHE_LINES-1];  //LUTRAM instantiated for cache
    (* ram_style = "distributed" *) logic [TAG_W-1:0] tag_mem [0:CACHE_LINES-1];
    logic [CACHE_LINES-1:0] valid;                       //flip-flops, cleared on reset

    logic [127:0] rd_line;
    logic [TAG_W-1:0] rd_tag;
    logic hit, miss, issue;

    assign rd_line = line_mem[req_index];
    assign rd_tag = tag_mem[req_index];
    assign hit = valid[req_index] & (rd_tag == req_tag);  // hit logic
    assign mem_di = dsp_sel ? dsp_do : sram_sel ? sram_q : rd_line[{req_off, 3'b000} +: 8];

    //miss handling
    logic busy;
    //Level handshake (4-phase) between the 21 MHz cache and the 100 MHz flash reader:
    //cache raises req_lvl and holds it; reader serves it, raises ack and ack_off (the line it fetched),
    //cache checks ack_off against what it asked for, drops req_lvl; reader then drops ack.
    //Unlike toggle handshakes this can't lose an event, and a stale answer left over from a reset
    //is detected (wrong ack_off) and retried instead of corrupting the cache.
    logic req_lvl;
    (* ASYNC_REG = "TRUE" *) logic ack_s0 = 1'b0;
    (* ASYNC_REG = "TRUE" *) logic ack_s1 = 1'b0;

    logic [21:0] req_line_off;
    logic [INDEX_W-1:0] fill_index;
    logic [TAG_W-1:0] fill_tag;

    logic [127:0] refill_line;     // from the flash reader (100 MHz domain, stable while ack is high)
    logic ack_lvl;         // from the flash reader (100 MHz domain)
    logic [21:0] ack_off;         // from the flash reader (stable while ack is high)

    logic ack_ok, fill_now;
    assign ack_ok = ack_s1 & (ack_off == req_line_off);
    assign fill_now = busy & req_lvl & ack_ok;

    assign miss = rom_req & ~hit;    //hit, busy, and stall signals
    assign issue = rst_n & ~busy & miss & ~ack_s1;
    assign cache_stall = busy | miss;

    always_ff @(posedge clk_21m or negedge rst_n) begin
        if (!rst_n) begin   //typical reset stuff
            busy <= 1'b0;
            req_lvl <= 1'b0;
            valid <= '0;
        end else begin
            if (issue) begin
                busy <= 1'b1;
            end else if (busy) begin
                if (!req_lvl && !ack_s1) begin
                    req_lvl <= 1'b1;                       //reraise the request
                end else if (req_lvl && ack_s1) begin
                    req_lvl <= 1'b0;                       //saw an ack: drop the request
                    if (ack_ok) begin
                        busy <= 1'b0;         //no longer busy
                        valid[fill_index] <= 1'b1;         //fill
                    end                                    //else stale ack: stay busy and retry
                end
            end
        end
    end

    always_ff @(posedge clk_21m) begin
        ack_s0 <= ack_lvl;
        ack_s1 <= ack_s0;   //two-flop syncronizer

        if (issue) begin    //if issue comes up, we will save some things
            req_line_off <= {rom_off[ROM_W-1:OFF_W], {OFF_W{1'b0}}};  //saving requested line offset
            fill_index <= req_index;  //saving fill index
            fill_tag <= req_tag;      //saving fill tag
        end

        if (fill_now) begin //filling cache slots
            line_mem[fill_index] <= refill_line;
            tag_mem[fill_index] <= fill_tag;
        end
    end

    //debug

    logic got_first;
    always_ff @(posedge clk_21m) begin
        if (!rst_n) begin
            got_first <= 1'b0;
        end else if (fill_now & ~got_first) begin
            got_first <= 1'b1;
            first_vec <= refill_line[111:96];
        end
    end

    always_ff @(posedge clk_21m) begin
        if (fill_now) begin
            last_fill_off  <= req_line_off[19:4];
            last_fill_head <= refill_line[15:0];
        end
    end

    //miss counter (debug LEDs)
    always_ff @(posedge clk_21m) begin
        if (!rst_n)     miss_count <= 24'd0;
        else if (issue) miss_count <= miss_count + 24'd1;
    end

    /*

    MIG 7-series DDR3 controller interfacing

    */
    logic [7:0] ddr3_state;
    assign cache_status = {ddr3_state, 4'b0000, rom_req, hit, miss, busy};

    //tie off unused inputs
    assign flash_ready = init_calib_complete;
    assign flash_id = 24'd0;
    assign flash_flags = 16'd0;

    snes_ddr3_reader u_ddr3_reader (
        .clk_ui (clk_ui),
        .ui_rst (ui_rst),
        .init_calib_complete (init_calib_complete),
        //4-phase CDC handshake with 21 MHz cache
        .req (req_lvl),
        .line_off (req_line_off),
        .line_data (refill_line),
        .ack (ack_lvl),
        .ack_off (ack_off),
        .dbg_state (ddr3_state),
        //MIG Native UI
        .app_addr (app_addr),
        .app_cmd (app_cmd),
        .app_en (app_en),
        .app_rdy (app_rdy),
        .app_rd_data (app_rd_data),
        .app_rd_data_valid (app_rd_data_valid)
    );

endmodule