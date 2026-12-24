module game_table (
    input  logic [2:0]  sel,
    output logic [23:0] base,      //flash start address of the ROM
    output logic [21:0] rom_mask,  //power-of-two size - 1
    output logic hirom,
    output logic sram2k,
    output logic has_dsp1   //cart has a DSP-1 coprocessor
);
    always_comb begin
        case (sel)
            3'd0: begin base = 24'h40_0000; rom_mask = 22'h07_FFFF; hirom = 0; sram2k = 1; has_dsp1 = 0; end //Mario
            3'd1: begin base = 24'h48_0000; rom_mask = 22'h0F_FFFF; hirom = 0; sram2k = 0; has_dsp1 = 0; end //Zelda
            3'd2: begin base = 24'h58_0000; rom_mask = 22'h3F_FFFF; hirom = 1; sram2k = 1; has_dsp1 = 0; end //DKC
            3'd3: begin base = 24'h98_0000; rom_mask = 22'h07_FFFF; hirom = 1; sram2k = 1; has_dsp1 = 1; end //Super Mario Kart           
            3'd4: begin base = 24'hC8_0000; rom_mask = 22'h3F_FFFF; hirom = 1; sram2k = 0; has_dsp1 = 0; end //FF3
            3'd5: begin base = 24'hF8_0000; rom_mask = 22'h07_FFFF; hirom = 0; sram2k = 0; has_dsp1 = 0; end //F-Zero
            default: begin base = 24'h40_0000; rom_mask = 22'h07_FFFF; hirom = 0; sram2k = 0; has_dsp1 = 0; end //falls back to Mario
        endcase
    end
endmodule