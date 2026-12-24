module joypad_shift_reg #(
    parameter int CLK_FREQ_HZ = 21_477_272 //match your SNES core master clock
)(
    input logic clk,
    input logic rst_n,
    input logic poll_trig,   //pulse high for 1 cycle once per frame (60 Hz)

    //physical Pmod Pins
    output logic joy_latch,
    output logic joy_clk,
    input logic joy_data,

    //active-high button output (1 = pressed) for MiSTer core
    //bit order: [15:12]=0, [11]=R, [10]=L, [9]=X, [8]=A, [7]=Right, [6]=Left, [5]=Down, [4]=Up, [3]=Start, [2]=Select, [1]=Y, [0]=B
    output logic [15:0] buttons
);

    //6 us half-period tick generator
    localparam int HALF_PERIOD_CYCLES = CLK_FREQ_HZ / 166_666;
    logic [$clog2(HALF_PERIOD_CYCLES)-1:0] tick_cnt;
    logic tick_6us;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tick_cnt <= '0;
            tick_6us <= 1'b0;
        end else if (tick_cnt == HALF_PERIOD_CYCLES - 1) begin
            tick_cnt <= '0;
            tick_6us <= 1'b1;
        end else begin
            tick_cnt <= tick_cnt + 1'b1;
            tick_6us <= 1'b0;
        end
    end

    // 2-FF Synchronizer for external joy_data pin
    logic data_sync_0, data_sync_1;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_sync_0 <= 1'b1;
            data_sync_1 <= 1'b1;
        end else begin
            data_sync_0 <= joy_data;
            data_sync_1 <= data_sync_0;
        end
    end

    // Polling FSM
    typedef enum logic [2:0] {
        IDLE,
        LATCH_HI_1,
        LATCH_HI_2,
        CLK_LOW,
        CLK_HIGH
    } state_t;

    state_t      state;
    logic [3:0]  bit_idx;
    logic [15:0] shift_reg;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= IDLE;
            joy_latch <= 1'b0;
            joy_clk   <= 1'b1; // Idle high per SNES spec
            bit_idx   <= '0;
            shift_reg <= 16'hFFFF;
            buttons   <= 16'h0000;
        end else begin
            case (state)
                IDLE: begin
                    joy_latch <= 1'b0;
                    joy_clk   <= 1'b1;
                    bit_idx   <= 4'd0;
                    if (poll_trig) begin
                        joy_latch <= 1'b1;
                        state     <= LATCH_HI_1;
                    end
                end

                // Hold LATCH high for 12 us (two 6 us ticks)
                LATCH_HI_1: if (tick_6us) state <= LATCH_HI_2;

                LATCH_HI_2: if (tick_6us) begin
                    joy_latch <= 1'b0;
                    state     <= CLK_LOW;
                end

                // Sample DATA, then drive CLOCK low for 6 us
                CLK_LOW: if (tick_6us) begin
                    shift_reg[bit_idx] <= data_sync_1;
                    joy_clk            <= 1'b0;
                    state              <= CLK_HIGH;
                end

                // Drive CLOCK high for 6 us (shifts next bit in controller)
                CLK_HIGH: if (tick_6us) begin
                    joy_clk <= 1'b1;
                    if (bit_idx == 4'd15) begin
                        buttons <= ~shift_reg; // Invert active-low to active-high
                        state   <= IDLE;
                    end else begin
                        bit_idx <= bit_idx + 1'b1;
                        state   <= CLK_LOW;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule