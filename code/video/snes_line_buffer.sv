
module snes_line_buffer (
    //SNES domain: 21.477 MHz
    input logic wr_clk,
    input logic wr_rst,
    input logic ppu_dotclk,
    input logic ppu_de,
    input logic ppu_hsync,      
    input logic ppu_vsync,
    input logic [7:0] ppu_r,
    input logic [7:0] ppu_g,
    input logic [7:0] ppu_b,

    //HDMI Domain: 640x480 @ ~60Hz, 25.175 MHz
    input logic rd_clk,
    input logic [9:0] hdmi_hc,        
    input logic [9:0] hdmi_vc,        
    output logic [7:0] out_r,
    output logic [7:0] out_g,
    output logic [7:0] out_b
);
    //3 banks of the ring buffer
    (* ram_style = "distributed" *) logic [14:0] line_ram [0:767]; 
    initial begin
        for (int i = 0; i < 768; i++) begin
            line_ram[i] = 15'd0;
        end
    end

    //SNES PPU writing into buffers
    logic [7:0] wr_x;
    logic [1:0] wr_bank;                //rings 0, 1, 2
    logic prev_de, prev_dotclk;

    always_ff @(posedge wr_clk) begin
        prev_de <= ppu_de;
        prev_dotclk <= ppu_dotclk;

        if (wr_rst) begin
            wr_x <= 8'd0;
            wr_bank <= 2'd0;
        end else begin
            //end of a visible line: restart the column counter and move on to the next bank
            if (prev_de && !ppu_de) begin
                wr_x <= 8'd0;
                wr_bank <= (wr_bank == 2'd2) ? 2'd0 : (wr_bank + 2'd1);
            end else if (ppu_de && !prev_dotclk && ppu_dotclk) begin
                line_ram[{wr_bank, wr_x}] <= {ppu_r[7:3], ppu_g[7:3], ppu_b[7:3]};
                wr_x <= wr_x + 8'd1;
            end
        end
    end

    //HDMI reading from buffers
    (* ASYNC_REG = "TRUE" *) logic [1:0] bank_s1 = 2'd0;
    (* ASYNC_REG = "TRUE" *) logic [1:0] bank_s2 = 2'd0;
    logic [1:0] rd_bank = 2'd0;

    always_ff @(posedge rd_clk) begin
        bank_s1 <= wr_bank;
        bank_s2 <= bank_s1;
        //start of each pair of HDMI lines: show the newest COMPLETED PPU line (the bank just before the one
        //that is being written right now). both HDMI lines of the pair use the same bank
        //decided on ODD HDMI lines (was even) to stay clear of the PPU line-completion edge
        if (hdmi_hc == 10'd400 && hdmi_vc[0]) begin
            rd_bank <= (bank_s2 == 2'd0) ? 2'd2 : (bank_s2 - 2'd1);
        end
    end

    logic in_box;
    logic [9:0] rel_x;
    logic [14:0] rgb555;

    assign in_box = (hdmi_hc >= 10'd64 && hdmi_hc < 10'd576) && (hdmi_vc >= 10'd20 && hdmi_vc < 10'd464);
    assign rel_x = hdmi_hc - 10'd64;

    always_ff @(posedge rd_clk) begin
        rgb555 <= line_ram[{rd_bank, rel_x[8:1]}];
    end

    always_comb begin
        if (in_box) begin
            out_r = {rgb555[14:10], rgb555[14:12]};
            out_g = {rgb555[9:5], rgb555[9:7]};
            out_b = {rgb555[4:0], rgb555[4:2]};
        end else begin
            out_r = 8'h00;
            out_g = 8'h00;
            out_b = 8'h00;
        end
    end

endmodule