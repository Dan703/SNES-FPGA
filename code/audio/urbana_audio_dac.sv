module urbana_audio_dac (
    input logic clk_21m,    //21.477 MHz SNES master clock
    input logic rst,
    input logic signed [15:0] pcm_l, //16-bit signed left channel from SNES DSP
    input logic signed [15:0] pcm_r, //16-bit signed right channel from SNES DSP
    output logic audio_l_out, //FPGA pin -> left
    output logic audio_r_out  //FPGA pin -> right
);

    logic [15:0] unsigned_l, unsigned_r;
    logic [16:0] acc_l, acc_r;

    assign unsigned_l ={~pcm_l[15], pcm_l[14:0]};
    assign unsigned_r ={~pcm_r[15], pcm_r[14:0]};

    always_ff @(posedge clk_21m) begin
        if(rst) begin
            acc_l <= 17'b0;
            acc_r <= 17'b0;
            audio_l_out <= 1'b0;
            audio_r_out <= 1'b0;
        end else begin
            acc_l <= {1'b0, acc_l[15:0]} + {1'b0, unsigned_l};
            audio_l_out <= acc_l[16];

            acc_r <= {1'b0, acc_r[15:0]} + {1'b0, unsigned_r};
            audio_r_out <= acc_r[16];
        end
    end


endmodule