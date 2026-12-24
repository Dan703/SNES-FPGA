`timescale 1ns / 1ps

module snes_ddr3_reader (
    input  logic         clk_ui,
    input  logic         ui_rst,               //active-high from MIG ui_clk_sync_rst
    input  logic         init_calib_complete,

    //4-phase level handshake from 21.477 MHz cache
    input  logic         req,
    input  logic [21:0]  line_off,             //16-byte aligned byte offset (bits [3:0] == 0)
    output logic [127:0] line_data,
    output logic         ack,
    output logic [21:0]  ack_off,
    output logic [7:0]   dbg_state,

    //MIG controller signals
    output logic [26:0]  app_addr,
    output logic [2:0]   app_cmd,
    output logic         app_en,
    input  logic         app_rdy,
    input  logic [127:0] app_rd_data,
    input  logic         app_rd_data_valid
);

    //2-FF synchronizer for req (21 MHz -> clk_ui)
    (* ASYNC_REG = "TRUE" *) logic req_s0 = 1'b0;
    (* ASYNC_REG = "TRUE" *) logic req_s1 = 1'b0;

    always_ff @(posedge clk_ui) begin
        if (ui_rst) begin
            req_s0 <= 1'b0;
            req_s1 <= 1'b0;
        end else begin
            req_s0 <= req;
            req_s1 <= req_s0;
        end
    end

    //FSM state definitions for interfacing with DDR3
    typedef enum logic [1:0] {
        S_IDLE      = 2'd0,
        S_SEND_CMD  = 2'd1,
        S_WAIT_DATA = 2'd2,
        S_WAIT_DROP = 2'd3
    } state_t;

    state_t      state;
    logic [21:0] lat_off;

    // MIG Native UI command constant: 3'b001 = READ
    assign app_cmd = 3'b001;

    assign app_addr = {6'd0, lat_off[21:1]};
    assign app_en   = (state == S_SEND_CMD);

    assign dbg_state = {6'd0, state};

    always_ff @(posedge clk_ui) begin
        if (ui_rst) begin
            state     <= S_IDLE;
            ack       <= 1'b0;
            ack_off   <= 22'd0;
            lat_off   <= 22'd0;
            line_data <= 128'd0;
        end else begin
            case (state)
                S_IDLE: begin   
                    ack <= 1'b0;
                    if (init_calib_complete && req_s1) begin
                        lat_off <= line_off;
                        state   <= S_SEND_CMD;
                    end
                end
                S_SEND_CMD: begin
                    // Hold app_en high until MIG accepts the command
                    if (app_rdy) begin
                        state <= S_WAIT_DATA;
                    end
                end

                S_WAIT_DATA: begin
                    // Wait for MIG to report valid data -> handshake occurs and data is sent in
                    if (app_rd_data_valid) begin
                        line_data <= app_rd_data;
                        ack_off   <= lat_off;
                        ack       <= 1'b1;
                        state     <= S_WAIT_DROP;
                    end
                end

                S_WAIT_DROP: begin
                    // Wait for 21 MHz cache to see ack and drop req
                    if (!req_s1) begin
                        ack   <= 1'b0;
                        state <= S_IDLE;
                    end
                end
            endcase
        end
    end

endmodule