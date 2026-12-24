`timescale 1ns / 1ps

module snes_rom_loader (
    input logic clk_ui,
    input logic ui_rst,
    input logic init_calib_complete,
    input logic flash_ready,
    input logic [21:0] rom_mask,
    output logic boot_done,

    //4-phase handshake with snes_flash_reader (100 MHz domain)
    output logic flash_req,
    output logic [21:0] flash_line_off,
    input logic [127:0] flash_line_data,
    input logic flash_ack,
    input logic [21:0] flash_ack_off,

    //MIG write signals
    output logic [26:0] app_addr,
    output logic [2:0] app_cmd,
    output logic app_en,
    input logic app_rdy,
    output logic [127:0] app_wdf_data,
    output logic app_wdf_wren,
    output logic app_wdf_end,
    input logic app_wdf_rdy
);

    (* ASYNC_REG = "TRUE" *) logic fl_rdy_s0 = 1'b0, fl_rdy_s1 = 1'b0;
    (* ASYNC_REG = "TRUE" *) logic fl_ack_s0 = 1'b0, fl_ack_s1 = 1'b0;

    always_ff @(posedge clk_ui) begin
        if (ui_rst) begin
            fl_rdy_s0 <= 1'b0; 
            fl_rdy_s1 <= 1'b0;
            fl_ack_s0 <= 1'b0; 
            fl_ack_s1 <= 1'b0;
        end else begin
            fl_rdy_s0 <= flash_ready; 
            fl_rdy_s1 <= fl_rdy_s0;
            fl_ack_s0 <= flash_ack;   
            fl_ack_s1 <= fl_ack_s0;
        end
    end

    //boot states for rom loader FSM
    typedef enum logic [2:0] {
        S_WAIT_INIT = 3'd0,
        S_FLASH_REQ = 3'd1,
        S_FLASH_DRP = 3'd2,
        S_MIG_WR = 3'd3,
        S_DONE = 3'd4
    } state_t;

    state_t state;
    logic [21:0] cur_off;
    logic [21:0] end_off;
    logic [127:0] lat_data;
    logic cmd_sent;
    logic wdf_sent;

    assign boot_done = (state == S_DONE);
    assign flash_line_off = cur_off;

    assign app_cmd = 3'b000;
    assign app_addr = {6'd0, cur_off[21:1]};
    assign app_wdf_data = lat_data;
    assign app_en = (state == S_MIG_WR) && !cmd_sent;
    assign app_wdf_wren = (state == S_MIG_WR) && !wdf_sent;
    assign app_wdf_end = app_wdf_wren;

    //next state logic
    always_ff @(posedge clk_ui) begin
        if (ui_rst) begin
            state <= S_WAIT_INIT;
            flash_req <= 1'b0;
            cur_off <= 22'd0;
            end_off <= 22'd0;
            lat_data <= 128'd0;
            cmd_sent <= 1'b0;
            wdf_sent <= 1'b0;
        end else begin
            case (state)
                S_WAIT_INIT: begin
                    flash_req <= 1'b0;
                    if (init_calib_complete && fl_rdy_s1 && !fl_ack_s1) begin
                        cur_off <= 22'd0;
                        end_off <= {rom_mask[21:4], 4'b0000};
                        flash_req <= 1'b1;
                        state <= S_FLASH_REQ;
                    end
                end

                S_FLASH_REQ: begin
                    if (fl_ack_s1) begin
                        flash_req <= 1'b0;
                        if (flash_ack_off == cur_off) begin
                            lat_data <= flash_line_data;
                            state <= S_FLASH_DRP;
                        end else begin
                            state <= S_WAIT_INIT;
                        end
                    end
                end

                S_FLASH_DRP: begin
                    if (!fl_ack_s1) begin
                        cmd_sent <= 1'b0;
                        wdf_sent <= 1'b0;
                        state <= S_MIG_WR;
                    end
                end

                S_MIG_WR: begin
                    if (app_en && app_rdy) cmd_sent <= 1'b1;
                    if (app_wdf_wren && app_wdf_rdy) wdf_sent <= 1'b1;
                    if ((cmd_sent || (app_en && app_rdy)) && (wdf_sent || (app_wdf_wren && app_wdf_rdy))) begin
                        if (cur_off == end_off) begin
                            state <= S_DONE;
                        end else begin
                            cur_off <= cur_off + 22'd16;
                            flash_req <= 1'b1;
                            state <= S_FLASH_REQ;
                        end
                    end
                end

                S_DONE: begin
                    flash_req <= 1'b0;
                end

                default: state <= S_WAIT_INIT;
            endcase
        end
    end

endmodule