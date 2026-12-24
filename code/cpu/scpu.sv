`timescale 1ns / 1ps

module SCPU (
    input  logic        CLK,
    input  logic        RST_N,
    input  logic        ENABLE,

    output logic [23:0] CA,
    output logic        CPURD_N,
    output logic        CPUWR_N,

    output logic [7:0]  PA,
    output logic        PARD_N,
    output logic        PAWR_N,
    input  logic [7:0]  DI,
    output logic [7:0]  DO,

    output logic        RAMSEL_N,
    output logic        ROMSEL_N,

    output logic [7:6]  JPIO67,
    output logic        REFRESH,

    output logic        SYSCLK,
    output logic        SYSCLKF_CE,
    output logic        SYSCLKR_CE,

    input  logic        HBLANK,
    input  logic        VBLANK,

    input  logic        IRQ_N,

    input  logic [1:0]  JOY1_DI,
    input  logic [1:0]  JOY2_DI,
    output logic        JOY_STRB,
    output logic        JOY1_CLK,
    output logic        JOY2_CLK,
    output logic [63:0] SNI_JOY,      

    input  logic        TURBO,
    input  logic        SS_BUSY,
    input  logic        DBG_CPU_EN
);
    // ---- clocks ----
    logic        EN;
    logic        CLK4_CE_F, CLK4_CE_R, CLK8_CE_F;           
    logic        INT_CLK;
    logic        INT_CLKR_CE, INT_CLKF_CE;
    logic [3:0]  P65_CLK_CNT;
    logic [2:0]  DMA_CLK_CNT;
    localparam logic [2:0] DMA_LAST_CLOCK = 3'b111;
    localparam logic [2:0] DMA_MID_CLOCK  = 3'b011;
    logic [3:0]  CPU_LAST_CLOCK;
    logic [3:0]  CPU_MID_CLOCK;
    logic        CPU_ACTIVEr, DMA_ACTIVEr;
    logic [7:0]  P65_RST_CNT;
    logic [8:0]  H_CNT;
    logic [8:0]  V_CNT;

    // ---- 65C816 ----
    logic        P65_R_WN;
    logic [23:0] P65_A;
    logic [7:0]  P65_DO;
    logic [7:0]  P65_DI;
    logic        P65_NMI_N, P65_IRQ_N;
    logic        P65_RST_N;
    logic        P65_EN;
    logic        P65_VPA, P65_VDA;

    typedef enum logic [1:0] {XSLOW, SLOW, FAST, SLOWFAST} speed_t;
    speed_t      SPEED;

    // ---- CPU bus ----
    logic [23:0] INT_A;
    logic        INT_CPUWR_N, INT_CPURD_N;
    logic        INT_RAMSEL_N, INT_ROMSEL_N;
    logic        IO_SEL;
    logic        CPU_WR, CPU_RD;
    logic        R40XX_41XX;

    // ---- DMA bus ----
    logic [23:0] DMA_A;
    logic [7:0]  DMA_B;
    logic        DMA_DIR;
    logic        DMA_A_WR, HDMA_A_WR, DMA_A_RD, HDMA_A_RD;
    logic        DMA_B_WR, DMA_B_RD, HDMA_B_WR, HDMA_B_RD;

    // ---- CPU IO registers ----
    logic [7:0]  MDR;
    logic        NMI_EN;
    logic [1:0]  HVIRQ_EN;
    logic        AUTO_JOY_EN;
    logic [7:0]  WRIO;
    logic [7:0]  WRMPYA;                                   
    logic [15:0] WRDIVA;
    logic [8:0]  HTIME;
    logic [8:0]  VTIME;
    logic [7:0]  MDMAEN;
    logic [7:0]  HDMAEN;
    logic        MEMSEL;
    logic [15:0] RDDIV, RDMPY;

    logic        NMI_FLAG, IRQ_FLAG;
    logic        MUL_REQ, DIV_REQ;
    logic [3:0]  MATH_CLK_CNT;
    logic [22:0] MATH_TEMP;
    logic [1:0]  HBLANK_FF, VBLANK_FF;
    logic        H6_VBLANK_FF;
    logic        FALLING_VBLANK, LONG_FALLING_VBLANK;
    logic [1:0]  IRQ_TIME_FF;
    logic        IRQ_TIME_FF2;

    logic        REFRESH_EN, REFRESH_EN2, REFRESH_EN3;
    logic        REFRESHED;

    // ---- DMA registers (8 channels) ----
    logic [7:0]  DMAP   [8];
    logic [7:0]  BBAD   [8];
    logic [15:0] A1T    [8];
    logic [7:0]  A1B    [8];
    logic [15:0] DAS    [8];
    logic [7:0]  DASB   [8];
    logic [15:0] A2A    [8];
    logic [7:0]  NTLR   [8];
    logic [7:0]  UNUSED [8];

    logic [2:0]  DMA_CH, DMA_CH_IND, DMA_CH_LATCH;        
    logic        DMA_RUN, HDMA_RUN, DMA_PATTERN_END;
    logic        DMA_ACTIVE;
    logic [7:0]  HDMA_CH_WORK, HDMA_CH_RUN, HDMA_CH_DO;
    logic [7:0]  HDMA_CH_EN;
    logic        HDMA_EN, HDMA_START, HDMA_INIT_START;
    logic [7:0]  DMA_CH_EN;
    logic        DMA_TRANSFER, HDMA_TRANSFER, FETCH_SCANLINE_COUNTER, FETCH_IND_ADDR, HDMA_BUS_ACTIVE;
    logic        HDMA_CH_LAST, HDMA_CH_LAST_IND;
    logic        LONG_FALLING_VBLANK_FF;
    logic [1:0]  HDMA_HBLANK_EDGE, HDMA_VBLANK_EDGE;

    typedef enum logic [1:0] {DS_IDLE, DS_INIT, DS_TRANSFER, DS_NEXT} ds_t;
    ds_t         DS;

    typedef enum logic [2:0] {HDS_IDLE, HDS_INIT, HDS_INIT_IND, HDS_INIT_END, HDS_TRANSFER} hds_t;
    hds_t        HDS;

    logic        HDMA_INIT_STEP;
    logic [1:0]  DMA_TRMODE_STEP, HDMA_TRMODE_STEP;

    // B-bus address offset for each step of each DMA transfer mode (DMAP[2:0])
    localparam logic [1:0] DMA_TRMODE_TAB [8][4] = '{
        '{2'b00, 2'b00, 2'b00, 2'b00},   // mode 0: 1 register
        '{2'b00, 2'b01, 2'b00, 2'b01},   // mode 1: 2 registers (p, p+1)
        '{2'b00, 2'b00, 2'b00, 2'b00},   // mode 2: 1 register written twice
        '{2'b00, 2'b00, 2'b01, 2'b01},   // mode 3: 2 registers, each twice
        '{2'b00, 2'b01, 2'b10, 2'b11},   // mode 4: 4 registers
        '{2'b00, 2'b01, 2'b00, 2'b01},   // mode 5: same as 1
        '{2'b00, 2'b00, 2'b00, 2'b00},   // mode 6: same as 2
        '{2'b00, 2'b00, 2'b01, 2'b01}    // mode 7: same as 3
    };
    // last step index of each transfer mode's pattern
    localparam logic [1:0] DMA_TRMODE_LEN [8] = '{2'b00, 2'b01, 2'b01, 2'b11, 2'b11, 2'b11, 2'b01, 2'b11};

    // --------------------------------------------------------------
    // Helper functions
    // GetDMACh returns the lowest-numbered channel whose bit is set.
    // IsLastHDMACh checks whether any higher channel still has HDMA work;
    // if none do, the current channel is the last one this line.
    // --------------------------------------------------------------

    function automatic logic [2:0] GetDMACh(input logic [7:0] data);
        logic b1, b2, b3, b4, b5, b6, b7;    
        logic [2:0] v;
        b1 = ~data[0] & data[1];
        b2 = ~data[0] & ~data[1] & data[2];
        b3 = ~data[0] & ~data[1] & ~data[2] & data[3];
        b4 = ~data[0] & ~data[1] & ~data[2] & ~data[3] & data[4];
        b5 = ~data[0] & ~data[1] & ~data[2] & ~data[3] & ~data[4] & data[5];
        b6 = ~data[0] & ~data[1] & ~data[2] & ~data[3] & ~data[4] & ~data[5] & data[6];
        b7 = ~data[0] & ~data[1] & ~data[2] & ~data[3] & ~data[4] & ~data[5] & ~data[6] & data[7];
        
        v[0] = b1 | b3 | b5 | b7;
        v[1] = b2 | b3 | b6 | b7;
        v[2] = b4 | b5 | b6 | b7;
  
        return v;
    endfunction

    function automatic logic IsLastHDMACh(input logic [7:0] data, input logic [2:0] ch);

        logic [7:0] temp;
        temp = data >> ({1'b0, ch} + 1'b1);
        if (temp == 8'h00) begin
            return 1;
        end else begin
            return 0;
        end

    endfunction

    // ---- joypads ----
    logic [15:0] JOY1_DATA, JOY2_DATA, JOY3_DATA, JOY4_DATA;
    logic        AUTO_JOY_CLK;
    logic        OLD_JOY_STRB, AUTO_JOY_STRB;
    logic        OLD_JOY1_CLK, OLD_JOY2_CLK;
    logic [5:0]  JOY_POLL_CLK;
    logic [4:0]  JOY_POLL_CNT;
    logic        JOY_POLL_STRB;
    logic        JOYRD_BUSY;
    logic        JOY_POLL_RUN;
    logic        JOY_VBLANK_OLD;

    // --------------------------------------------------------------
    // Bus cycle length
    // A bus cycle is 6, 8 or 12 master clocks depending on what is being
    // accessed. MID_CLOCK is where the CPU clock rises, LAST_CLOCK is where
    // the cycle ends. A cycle that hits a refresh is always treated as slow.
    // --------------------------------------------------------------

    assign DMA_ACTIVE = DMA_RUN | HDMA_RUN;  

    always_comb begin
        if (REFRESHED && CPU_ACTIVEr) begin
            CPU_MID_CLOCK  = 4'h2;
            CPU_LAST_CLOCK = 4'h7;
        end else if (SPEED == FAST || (SPEED == SLOWFAST && MEMSEL)) begin
            CPU_MID_CLOCK  = 4'h2;
            CPU_LAST_CLOCK = 4'h5;
        end else if (SPEED == SLOW || (SPEED == SLOWFAST && !MEMSEL)) begin
            CPU_MID_CLOCK  = 4'h2;
            CPU_LAST_CLOCK = 4'h7;
        end else begin                                 // XSLOW
            CPU_MID_CLOCK  = 4'h2;
            CPU_LAST_CLOCK = 4'hB;
        end
    end

     // --------------------------------------------------------------
    // Clock counters and bus ownership
    // P65_CLK_CNT counts master clocks inside the current CPU cycle and
    // DMA_CLK_CNT does the same for DMA, which always uses 8-clock cycles.
    // The CPU and DMA only trade the bus at the end of a cycle so neither
    // gets cut off halfway through an access. The 65816 is held in reset
    // for 150 clocks after startup.
    // --------------------------------------------------------------
    
    always_ff @(posedge CLK or negedge RST_N) begin
        if (!RST_N) begin
            P65_CLK_CNT <= '0;
            DMA_CLK_CNT <= '0;
            CPU_ACTIVEr <= 1'b1;
            DMA_ACTIVEr <= 1'b0;
            P65_RST_CNT <= '0;
            P65_RST_N   <= 1'b0;
        end else begin
            DMA_CLK_CNT <= DMA_CLK_CNT + 1;
            if (DMA_CLK_CNT == DMA_LAST_CLOCK) begin
                DMA_CLK_CNT <= '0;                       
            end

            P65_CLK_CNT <= P65_CLK_CNT + 1;
            if (P65_CLK_CNT >= CPU_LAST_CLOCK) begin
                P65_CLK_CNT <= '0;
            end

            if (!DMA_ACTIVEr && DMA_ACTIVE && DMA_CLK_CNT == DMA_LAST_CLOCK && !REFRESHED) begin
                DMA_ACTIVEr <= 1'b1;
            end else if (DMA_ACTIVEr && !DMA_ACTIVE && !REFRESHED) begin
                DMA_ACTIVEr <= 1'b0;
            end

            if (CPU_ACTIVEr && DMA_ACTIVE && !DMA_ACTIVEr && !REFRESHED) begin
                CPU_ACTIVEr <= 1'b0;
            end else if (!CPU_ACTIVEr && !DMA_ACTIVE && P65_CLK_CNT >= CPU_LAST_CLOCK && !REFRESHED) begin
                CPU_ACTIVEr <= 1'b1;
            end

            if (P65_RST_CNT == 8'd149) begin             // 150 - 1
                P65_RST_N <= 1'b1;
            end else begin
                P65_RST_CNT <= P65_RST_CNT + 1;
            end
        end
    end

    // divided-down enables used by the H/V counter, refresh and joypad logic
    assign CLK4_CE_F = (DMA_CLK_CNT[1:0] == 2'b01);
    assign CLK4_CE_R = (DMA_CLK_CNT[1:0] == 2'b11);
    assign CLK8_CE_F = (DMA_CLK_CNT[2:0] == 3'b011);

   
    // --------------------------------------------------------------
    // CPU clock edges
    // INT_CLKR_CE marks the rising edge of a bus cycle and INT_CLKF_CE the
    // falling edge, taken from whichever counter owns the bus. The rest of
    // the chip times itself off these two pulses instead of a real clock.
    // --------------------------------------------------------------

    always_ff @(posedge CLK or negedge RST_N) begin
        if(~RST_N) begin
            INT_CLKF_CE <= 0;
            INT_CLKR_CE <= 0;
            INT_CLK <= 1;
        end else begin
            INT_CLKF_CE <= 0;
            INT_CLKR_CE <= 0;
            if (DMA_ACTIVEr || ~ENABLE) begin
                if(DMA_CLK_CNT == DMA_MID_CLOCK) begin
                    INT_CLKR_CE <= 1;
                end else if(DMA_CLK_CNT == DMA_LAST_CLOCK) begin
                    INT_CLKF_CE <= 1;
                end
            end else if (CPU_ACTIVEr) begin
                if (P65_CLK_CNT == CPU_MID_CLOCK) begin
                    INT_CLKR_CE <= 1;
                end else if (P65_CLK_CNT >= CPU_LAST_CLOCK) begin
                    INT_CLKF_CE <= 1;
                end
            end
            if (INT_CLKR_CE) begin
                INT_CLK <= 1;
            end else if (INT_CLKF_CE) begin
                INT_CLK <= 0;
            end
        end
    end

    // EN drops during refresh, P65_EN drops while DMA has the bus
    assign EN = ENABLE & ~(REFRESHED);
    assign P65_EN = ~(DMA_ACTIVE) & ENABLE;
    assign SYSCLK = INT_CLK;
    assign SYSCLKF_CE = INT_CLKF_CE;
    assign SYSCLKR_CE = INT_CLKR_CE;

    // 65C816 core. Only steps on a falling edge, and never during refresh.
    P65C816 P65C816 (
        .CLK     (CLK),
        .RST_N   (P65_RST_N),
        .CE      (~REFRESHED & INT_CLKF_CE & DBG_CPU_EN),
        .WE      (P65_R_WN),
        .D_IN    (P65_DI),
        .D_OUT   (P65_DO),
		.A_OUT	 (P65_A),
		.RDY_IN  (P65_EN),
		.NMI_N   (P65_NMI_N),    
		.IRQ_N   (P65_IRQ_N),
		.ABORT_N (1'b1),
		.VPA     (P65_VPA),
		.VDA     (P65_VDA),
        .RDY_OUT (),          
        .MLB     (),
        .VPB     ()
    );

    // --------------------------------------------------------------
    // Access speed decode
    // Picks the speed of the current access from the 65816 address.
    // $4000-$41FF is extra slow, WRAM and $6000-$7FFF are slow, and ROM in
    // banks $80+ runs fast when MEMSEL ($420D) is set. Internal cycles with
    // no bus access always run fast.
    // --------------------------------------------------------------

    always_comb begin
        SPEED      = SLOW;
        R40XX_41XX = 1'b0;

        if (!P65_VPA && !P65_VDA) begin                         // internal cycle, no bus access
            SPEED = FAST;
        end else if (!P65_A[22]) begin                          // $00-$3F, $80-$BF | system area
            if (P65_A[15:9] == 7'b0100000) begin                // $4000-$41FF | XSlow
                SPEED      = XSLOW;
                R40XX_41XX = 1'b1;
            end else if (P65_A[15:13] == 3'b000 ||              // $0000-$1FFF | Slow
                         P65_A[15:13] == 3'b011) begin          // $6000-$7FFF | Slow
                SPEED = SLOW;
            end else if (P65_A[15]) begin                       // $8000-$FFFF | Fast,Slow
                if (!P65_A[23]) SPEED = SLOW;
                else            SPEED = SLOWFAST;
            end else begin
                SPEED = FAST;
            end
        end else if (P65_A[23:22] == 2'b01) begin               // $40-$7F | Slow
            SPEED = SLOW;
        end else if (P65_A[23:22] == 2'b11) begin               // $C0-$FF | Fast,Slow
            SPEED = SLOWFAST;
        end
    end

    // --------------------------------------------------------------
    // A-bus address decode
    // DMA drives the address while it owns the bus, otherwise the CPU does.
    // Low WRAM ($0000-$1FFF in the system banks) is remapped to $7E:0000.
    // RAMSEL/ROMSEL tell the outside world if this is WRAM or cartridge space.
    // --------------------------------------------------------------
    assign INT_A = (HDMA_RUN || DMA_RUN) ? DMA_A : P65_A;
    

    always_comb begin

        INT_ROMSEL_N = 1'b1;
        INT_RAMSEL_N = 1'b1;
        CA = INT_A;

        if (INT_A[22] == 1'b0) begin
            if(INT_A [15:13] == 3'b0) begin
                CA[23:13] = {8'h7E, 3'b000};
                INT_RAMSEL_N = 0;
            end else if (INT_A[15] == 1'b1) begin
                INT_ROMSEL_N = 1'b0;
            end
        end else begin
            if(INT_A[23:17] == 7'b0111111) begin
                INT_RAMSEL_N = 0;
            end else if (INT_A[23:22] == 2'b01 || INT_A[23:22] == 2'b11) begin
                INT_ROMSEL_N = 0;
            end
        end
    end 

    assign RAMSEL_N = INT_RAMSEL_N;
    assign ROMSEL_N = INT_ROMSEL_N;


    // --------------------------------------------------------------
    // CPU read/write strobes
    // Read or write goes active on the rising edge of the cycle and drops on
    // the falling edge. Only fires when the 65816 has a valid address.
    // --------------------------------------------------------------
    always_ff @(posedge CLK or negedge RST_N) begin
        if(!RST_N) begin
            CPU_WR <= 0;
            CPU_RD <= 0;
        end else begin
            if (EN) begin
                if (P65_EN && (P65_VPA || P65_VDA) && INT_CLKR_CE) begin
                    CPU_WR <= !P65_R_WN;
                    CPU_RD <= P65_R_WN;
                end else if (INT_CLKF_CE) begin
                    CPU_WR <= 0;
                    CPU_RD <= 0;
                end
            end
        end
    end

    // --------------------------------------------------------------
    // B-bus and A-bus strobe mux
    // Priority is HDMA, then DMA, then the CPU. The CPU only uses the B-bus
    // (PPU/APU registers) when it accesses $2100-$21FF. Otherwise the B-bus
    // sits idle at $FF with both strobes high.
    // --------------------------------------------------------------

    always_comb begin

        if (HDMA_BUS_ACTIVE && EN) begin
            PA = DMA_B;
            PARD_N = ~HDMA_B_RD;
            PAWR_N = ~HDMA_B_WR;
        end else if (DMA_TRANSFER && EN) begin
            PA = DMA_B;
            PARD_N = ~DMA_B_RD;
            PAWR_N = ~DMA_B_WR;
        end else if (P65_A[22] == 1'b0 && P65_A[15:8] == 8'h21 && P65_EN) begin
            PA = P65_A[7:0];
            PARD_N = ~CPU_RD;
            PAWR_N = ~CPU_WR;
        end else begin
            PA = 8'hFF;
            PARD_N = 1'b1;
            PAWR_N = 1'b1;
        end

        if(HDMA_BUS_ACTIVE && EN) begin
            INT_CPURD_N = ~HDMA_A_RD;
            INT_CPUWR_N = ~HDMA_A_WR;
        end else if (DMA_TRANSFER && EN) begin
            INT_CPURD_N = ~DMA_A_RD;
            INT_CPUWR_N = ~DMA_A_WR;
        end else if (P65_EN) begin
            INT_CPURD_N = ~CPU_RD;
            INT_CPUWR_N = ~CPU_WR;
        end else begin
            INT_CPURD_N = 1'b1;
            INT_CPUWR_N = 1'b1;
        end
    
    end

    assign CPURD_N = INT_CPURD_N;
    assign CPUWR_N = INT_CPUWR_N;

    // IO_SEL: CPU is accessing the internal registers at $4000-$43FF
   assign IO_SEL = EN && P65_EN && !P65_A[22] && (P65_A[15:10] == 6'b010000) && (P65_VPA || P65_VDA);

    // --------------------------------------------------------------
    // $420x control registers
    // $4200 enables NMI, the H/V timer IRQ and joypad auto-read.
    // Also holds WRIO ($4201), the IRQ trigger position HTIME/VTIME
    // ($4207-$420A) and MEMSEL ($420D) for fast ROM.
    // --------------------------------------------------------------

    always_ff @(posedge CLK or negedge RST_N) begin
        if(~RST_N) begin
            AUTO_JOY_EN <= 0;
            HVIRQ_EN <= '0;
            NMI_EN <= 0;
            HTIME <= '1;
            VTIME <= '1;
            WRIO <= '1;
            MEMSEL <= 0;
        end else begin
            if (ENABLE && INT_CLKF_CE) begin
                if (P65_A[15:8] == 8'h42 && ~P65_R_WN && IO_SEL) begin
                    case (P65_A[7:0])
                        8'h00: begin
                            AUTO_JOY_EN <= P65_DO[0];
                            HVIRQ_EN <= P65_DO[5:4];
                            NMI_EN <= P65_DO[7];
                        end
                        8'h01: begin
                            WRIO <= P65_DO;
                        end
                        8'h07: begin
                            HTIME[7:0] <= P65_DO;
                        end
                        8'h08: begin
                            HTIME[8] <= P65_DO[0];
                        end
                        8'h09: begin
                            VTIME[7:0] <= P65_DO;
                        end
                        8'h0A: begin
                            VTIME[8] <= P65_DO[0];
                        end
                        8'h0D: begin
                            MEMSEL <= P65_DO[0];
                        end
                        default: ;
                    endcase
                end
            end
        end 
    end

    // --------------------------------------------------------------
    // H/V counters, NMI and IRQ
    // H_CNT and V_CNT track the current dot and scanline, reset by the
    // falling edges of HBLANK and VBLANK from the PPU. NMI_FLAG sets at the
    // start of vblank and clears when $4210 is read. IRQ_FLAG sets when the
    // counters hit HTIME/VTIME and clears when $4211 is read.
    // --------------------------------------------------------------

    always_ff @(posedge CLK or negedge RST_N) begin

        logic RDNMI_READ, TIMEUP_READ, H_TIME, V_TIME, IRQ_TIME;    
        if (!RST_N) begin
            HBLANK_FF <= '0;
			VBLANK_FF <= '0;
			H6_VBLANK_FF <= 0;
			IRQ_TIME_FF <= '0;
			IRQ_TIME_FF2 <= 0;
			H_CNT <= '0;
			V_CNT <= '0;
			NMI_FLAG <= 0; 
			IRQ_FLAG <= 0;
            P65_NMI_N <= 1;
            P65_IRQ_N <= 1;
        end else begin
            RDNMI_READ  = P65_R_WN && (P65_A[15:0] == 16'h4210) && IO_SEL;
            TIMEUP_READ = P65_R_WN && (P65_A[15:0] == 16'h4211) && IO_SEL;  
            H_TIME      = (H_CNT == HTIME);
            V_TIME      = (V_CNT == VTIME);
            case (HVIRQ_EN)
                2'b00: IRQ_TIME = 1'b0;
                2'b01: IRQ_TIME = H_TIME;
                2'b10: IRQ_TIME = V_TIME;
                2'b11: IRQ_TIME = H_TIME && V_TIME;
            endcase

            if(ENABLE) begin
                if (CLK4_CE_R) begin
                    HBLANK_FF <= {HBLANK_FF[0], HBLANK};
                    VBLANK_FF <= {VBLANK_FF[0], VBLANK};
                    if (H_CNT[6:0] == 7'b0111111) begin
                        H6_VBLANK_FF <= VBLANK_FF[0];
                    end
                end

                if (HBLANK_FF == 2'b10) begin
                    H_CNT <= '0;
                end else if (CLK4_CE_R) begin
                    H_CNT <= H_CNT + 1;
                end

                if (VBLANK_FF == 2'b10 && ~CLK4_CE_R) begin
                    V_CNT <= '0;
                end else if (~HBLANK && HBLANK_FF[0] && CLK4_CE_R) begin
                    V_CNT <= V_CNT + 1;
                end

                if (~VBLANK) begin
                    NMI_FLAG <= 0;
                end else if (VBLANK_FF == 2'b01) begin
                    NMI_FLAG <= 1;
                end else if (RDNMI_READ && INT_CLKF_CE) begin
                    NMI_FLAG <= 0;
                end

                if (CLK4_CE_R) begin
                    IRQ_TIME_FF <= {IRQ_TIME_FF[0], IRQ_TIME};
                end

                if (IRQ_TIME_FF == 2'b01) begin
                    IRQ_TIME_FF2 <= 1;
                end else begin
                    IRQ_TIME_FF2 <= 0;
                end

                if (HVIRQ_EN == 2'b00) begin
                    IRQ_FLAG <= 0;
                end else if (IRQ_TIME_FF2) begin
                    IRQ_FLAG <= 1;
                end else if (TIMEUP_READ && INT_CLKF_CE) begin
                    IRQ_FLAG <= 0;
                end
            end
            P65_NMI_N <= ~(NMI_FLAG & NMI_EN);
            P65_IRQ_N <= (~IRQ_FLAG) & IRQ_N;
        end
    end

    assign FALLING_VBLANK      = (VBLANK_FF == 2'b10);
    assign LONG_FALLING_VBLANK = (VBLANK_FF[0] == 1'b0) && H6_VBLANK_FF;

    // --------------------------------------------------------------
    // WRAM refresh
    // Once per scanline, around dot 128, the real chip pauses the CPU for
    // about 40 master clocks to refresh the DRAM. The delay chain lines the
    // pause up with the clock edges so the timing matches hardware.
    // --------------------------------------------------------------

    always_ff @(posedge CLK or negedge RST_N) begin
        logic H128_135, H10_11;

        if (!RST_N) begin
            REFRESH_EN <= 0;
            REFRESH_EN2 <= 0;
            REFRESH_EN3 <= 0;
            REFRESHED <= 0;
        end else begin
            H128_135 = ~H_CNT[8] & H_CNT[7] & ~H_CNT[6] & ~H_CNT[5] & ~H_CNT[4] & ~H_CNT[3];
            H10_11 = H_CNT[3] & H_CNT[1] & (H_CNT[0] | ~R40XX_41XX);
            if (CLK4_CE_F) begin
                if (H10_11) begin
                    REFRESH_EN <= 0;
                end else if (H128_135) begin
                    REFRESH_EN <= 1;
                end
            end
            if (CLK8_CE_F) begin
                REFRESH_EN2 <= REFRESH_EN;
            end 
            if (CLK4_CE_F) begin
                REFRESH_EN3 <= REFRESH_EN2;
            end

            if (ENABLE && INT_CLKF_CE) begin
                REFRESHED <= REFRESH_EN3;
            end
        end
    end

    // ---- real lines ----
    assign REFRESH = REFRESHED;  
    assign JPIO67  = WRIO[7:6];        

    // --------------------------------------------------------------
    // MDR (open bus)
    // Holds the last value seen on the data bus: updated on CPU writes,
    // CPU reads and DMA transfers. Reads from unmapped addresses return it.
    // --------------------------------------------------------------

    always_ff @(posedge CLK or negedge RST_N) begin
        if (!RST_N) begin
            MDR <= 8'hFF;
        end else begin
            if (INT_CLKR_CE) begin
                if (EN && P65_EN && (P65_VPA || P65_VDA) && !P65_R_WN) begin
                    MDR <= P65_DO;                  // CPU write: data the CPU is putting out
                end
            end else if (INT_CLKF_CE) begin
                if (EN && P65_EN && (P65_VPA || P65_VDA) && P65_R_WN) begin
                    MDR <= P65_DI;                  // CPU read: data coming in
                end else if (DMA_ACTIVE && EN) begin
                    MDR <= DI;                      // DMA: whatever is on the bus
                end
            end
        end
    end

    // --------------------------------------------------------------
    // Register read mux
    // Data going into the 65816. Normally it comes straight from the bus,
    // but reads of $42xx, $43xx and $4016/$4017 return the S-CPU's own
    // registers. Unused bits fill in from MDR, like on the real chip.
    // --------------------------------------------------------------

    always_comb begin
        P65_DI = DI;                                                        // normal bus read
        if (IO_SEL) begin
            P65_DI = MDR;                                                   // unmapped IO -> open bus
            if (P65_A[15:8] == 8'h42) begin
                case (P65_A[7:0])
                    8'h10:   P65_DI = {NMI_FLAG, MDR[6:4], 4'b0010};        // RDNMI
                    8'h11:   P65_DI = {IRQ_FLAG, MDR[6:0]};                 // TIMEUP
                    8'h12:   P65_DI = {VBLANK, HBLANK, MDR[5:1], JOYRD_BUSY}; // HVBJOY
                    8'h13:   P65_DI = 8'h00;                                // RDIO
                    8'h14:   P65_DI = RDDIV[7:0];                           // RDDIVL
                    8'h15:   P65_DI = RDDIV[15:8];                          // RDDIVH
                    8'h16:   P65_DI = RDMPY[7:0];                           // RDMPYL
                    8'h17:   P65_DI = RDMPY[15:8];                          // RDMPYH
                    8'h18:   P65_DI = JOY1_DATA[7:0];                       // JOY1L
                    8'h19:   P65_DI = JOY1_DATA[15:8];                      // JOY1H
                    8'h1A:   P65_DI = JOY2_DATA[7:0];                       // JOY2L
                    8'h1B:   P65_DI = JOY2_DATA[15:8];                      // JOY2H
                    8'h1C, 8'h1D, 8'h1E, 8'h1F: P65_DI = 8'h00;             // JOY3/JOY4: no multitap on this board
                endcase
            end else if (P65_A[15:7] == {8'h43, 1'b0}) begin               // $4300-$437F
                case (P65_A[3:0])
                    4'h0:        P65_DI = DMAP[P65_A[6:4]];                 // DMAPx
                    4'h1:        P65_DI = BBAD[P65_A[6:4]];                 // BBADx
                    4'h2:        P65_DI = A1T[P65_A[6:4]][7:0];             // A1TxL
                    4'h3:        P65_DI = A1T[P65_A[6:4]][15:8];            // A1TxH
                    4'h4:        P65_DI = A1B[P65_A[6:4]];                  // A1Bx
                    4'h5:        P65_DI = DAS[P65_A[6:4]][7:0];             // DASxL
                    4'h6:        P65_DI = DAS[P65_A[6:4]][15:8];            // DASxH
                    4'h7:        P65_DI = DASB[P65_A[6:4]];                 // DASBx
                    4'h8:        P65_DI = A2A[P65_A[6:4]][7:0];             // A2AxL
                    4'h9:        P65_DI = A2A[P65_A[6:4]][15:8];            // A2AxH
                    4'hA:        P65_DI = NTLR[P65_A[6:4]];                 // NTLRx
                    4'hB, 4'hF:  P65_DI = UNUSED[P65_A[6:4]];               // UNUSEDx
                    default:     P65_DI = MDR;
                endcase
            end else if (P65_A[15:8] == 8'h40) begin
                case (P65_A[7:0])
                    8'h16:   P65_DI = {MDR[7:2], ~JOY1_DI[1], ~JOY1_DI[0]};        // old-style joypad 1
                    8'h17:   P65_DI = {MDR[7:5], 3'b111, ~JOY2_DI[1], ~JOY2_DI[0]}; // old-style joypad 2
                    default: P65_DI = MDR;
                endcase
            end
        end
    end

    // --------------------------------------------------------------
    // Multiply/divide unit
    // Writing $4203 starts an 8x8 multiply, writing $4206 starts a 16/8
    // divide. Like the real chip, the answer builds up one bit per cycle
    // (8 cycles to multiply, 16 to divide), so a game that reads too early
    // gets the same partial result it would on hardware.
    // --------------------------------------------------------------

    always_ff @(posedge CLK or negedge RST_N) begin
        if (!RST_N) begin
            WRMPYA <= '1;
            WRDIVA <= '1;
            RDDIV <= '0;
            RDMPY <= '0;
            MUL_REQ <= 0;
            DIV_REQ <= 0;
            MATH_CLK_CNT <= '0;
            MATH_TEMP <= '0;
        end else begin
            if (ENABLE && INT_CLKF_CE) begin
                //mult
                if (MUL_REQ) begin
                    if (RDDIV[0]) begin
                        RDMPY <= RDMPY + MATH_TEMP[15:0];
                    end
                    RDDIV <= {1'b0, RDDIV[15:1]};
                    MATH_TEMP <= {MATH_TEMP[21:0], 1'b0};
                    MATH_CLK_CNT <= MATH_CLK_CNT + 1;
                    if (MATH_CLK_CNT == 4'd7) begin
                        MUL_REQ <= 0;
                    end
                end

                //div
                if (DIV_REQ) begin
                    if (RDMPY >= MATH_TEMP) begin
                        RDMPY <= RDMPY - MATH_TEMP[15:0];
                        RDDIV <= {RDDIV[14:0], 1'b1};
                    end else begin
                        RDDIV <= {RDDIV[14:0], 1'b0};
                    end
                    MATH_TEMP <= {1'b0, MATH_TEMP[22:1]};
                    MATH_CLK_CNT <= MATH_CLK_CNT + 1;
                    if (MATH_CLK_CNT == 4'd15) begin
                        DIV_REQ <= 0;
                    end
                end

                //op start
                if (P65_A[15:8] == 8'h42 && P65_R_WN == 1'b0 && IO_SEL) begin
                    case (P65_A[7:0]) 
                        8'h02 : WRMPYA <= P65_DO;
                        8'h03 : begin
                            RDMPY <= '0;
                            if (~MUL_REQ && ~DIV_REQ) begin
                                RDDIV <= {P65_DO, WRMPYA};
                                MATH_TEMP <= {15'b0, P65_DO};
                                MATH_CLK_CNT <= '0;
                                MUL_REQ <= 1;
                            end
                        end 
                        8'h04 : WRDIVA[7:0] <= P65_DO;
                        8'h05 : WRDIVA[15:8] <= P65_DO;
                        8'h06 : begin
                            RDMPY <= WRDIVA;
                            if (~DIV_REQ && ~MUL_REQ) begin
                                MATH_TEMP <= {P65_DO, 15'b0};
                                MATH_CLK_CNT <= '0;
                                DIV_REQ <= 1;
                            end
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

    // --------------------------------------------------------------
    // HDMA and DMA channel select
    // A channel does HDMA this line if it is enabled, its table has not
    // ended and it has data to send. During HDMA the active channels come
    // from that, otherwise from $420B. GetDMACh picks the lowest one.
    // --------------------------------------------------------------

    assign HDMA_CH_EN = HDMAEN & HDMA_CH_RUN & HDMA_CH_DO;
    assign HDMA_CH_LAST = IsLastHDMACh(HDMA_CH_EN & HDMA_CH_WORK, DMA_CH);
    assign HDMA_EN = ((HDMAEN & HDMA_CH_RUN) != 8'h00);

    assign DMA_CH_EN = HDMA_RUN ? (HDMA_CH_WORK & HDMA_CH_RUN & HDMA_CH_DO) : MDMAEN;
    assign DMA_CH = GetDMACh(DMA_CH_EN);

    // --------------------------------------------------------------
    // DMA / HDMA engine
    // First section: CPU writes to $420B, $420C and the per-channel
    // $43x0-$43xA registers.
    // --------------------------------------------------------------

    always_ff @(posedge CLK or negedge RST_N) begin
        logic [15:0] NEXT_DAS;
        logic [7:0]  NEXT_NTLR;
        if (!RST_N) begin
            MDMAEN <= '0;
            HDMAEN <= '0;
            DMAP   <= '{default: 8'hFF};
            BBAD   <= '{default: 8'hFF};
            A1T    <= '{default: 16'hFFFF};
            A1B    <= '{default: 8'hFF};
            DAS    <= '{default: 16'hFFFF};
            DASB   <= '{default: 8'hFF};
            A2A    <= '{default: 16'hFFFF};
            NTLR   <= '{default: 8'hFF};
            UNUSED <= '{default: 8'hFF};            
            DMA_RUN <= 0;
            DMA_PATTERN_END <= 0;
            HDMA_RUN <= 0;
            HDMA_CH_RUN <= '0;
            HDMA_CH_DO <= '0;
            HDMA_CH_WORK <= '0;
            DMA_TRMODE_STEP <= '0;
            HDMA_TRMODE_STEP <= '0;
            HDMA_INIT_STEP <= 0;
            DS <= DS_IDLE;
            HDS <= HDS_IDLE;
            LONG_FALLING_VBLANK_FF <= 0;
            HDMA_VBLANK_EDGE       <= '0;
            HDMA_HBLANK_EDGE       <= '0;
            HDMA_INIT_START        <= 0;
            HDMA_START             <= 0;
            DMA_A                  <= '1;     // same as its per-cycle default
            DMA_B                  <= '1;
            DMA_DIR                <= 0;
            DMA_TRANSFER           <= 0;
            DMA_CH_LATCH           <= '0;
            FETCH_SCANLINE_COUNTER <= 0;
            FETCH_IND_ADDR         <= 0;
            HDMA_TRANSFER          <= 0;
            HDMA_BUS_ACTIVE        <= 0;
            DMA_CH_IND             <= '0;
            HDMA_CH_LAST_IND       <= 0;
        end else begin
            if (~P65_R_WN && IO_SEL && INT_CLKF_CE) begin
                if (P65_A[15:8] == 8'h42) begin
                    case (P65_A[7:0]) 
                        8'h0B: MDMAEN <= P65_DO;
                        8'h0C: HDMAEN <= P65_DO;
                        default: ;
                    endcase
                end else if (P65_A[15:7] == {8'h43, 1'b0}) begin
                    case (P65_A[3:0])
                        4'h0 : DMAP[P65_A[6:4]] <= P65_DO;
                        4'h1 : BBAD[P65_A[6:4]] <= P65_DO;
                        4'h2 : A1T[P65_A[6:4]][7:0] <= P65_DO;
                        4'h3 : A1T[P65_A[6:4]][15:8] <= P65_DO;
                        4'h4 : A1B[P65_A[6:4]] <= P65_DO;
                        4'h5 : DAS[P65_A[6:4]][7:0] <= P65_DO;
                        4'h6 : DAS[P65_A[6:4]][15:8] <= P65_DO;
                        4'h7 : DASB[P65_A[6:4]] <= P65_DO;
                        4'h8 : A2A[P65_A[6:4]][7:0] <= P65_DO;
                        4'h9 : A2A[P65_A[6:4]][15:8] <= P65_DO;
                        4'hA : NTLR[P65_A[6:4]] <= P65_DO;
                        4'hB, 4'hF : UNUSED[P65_A[6:4]] <= P65_DO;
                        default: ;
                    endcase
                end
            end

                // --------------------------------------------------------------
                // HDMA timing
                // HDMA reloads its tables just after vblank ends, then runs once per
                // scanline at the start of hblank. A pending HDMA waits for the current
                // DMA byte to finish before it takes over.
                // --------------------------------------------------------------

                if (CLK8_CE_F) begin
                    LONG_FALLING_VBLANK_FF <= LONG_FALLING_VBLANK;
                end
                if (INT_CLKR_CE) begin
                    HDMA_VBLANK_EDGE <= {HDMA_VBLANK_EDGE[0], LONG_FALLING_VBLANK_FF};
                    HDMA_HBLANK_EDGE <= {HDMA_HBLANK_EDGE[0], HBLANK};
                end
                if (INT_CLKF_CE) begin
                    if (HDMA_EN && HDMA_VBLANK_EDGE == 2'b01) begin
                        HDMA_INIT_START <= 1;
                    end
                    if (HDMA_EN && HDMA_HBLANK_EDGE == 2'b01 && ~VBLANK) begin
                        HDMA_START <= 1;
                    end
                end
                if(FALLING_VBLANK) begin
                    HDMA_CH_RUN <= '1;
                    HDMA_CH_DO <= '0;
                end

                    // --------------------------------------------------------------
                    // General DMA state machine
                    // Writing $420B starts it. Each cycle it moves one byte between the
                    // A-bus and the B-bus for the lowest enabled channel, stepping the
                    // A-bus address and counting DAS down. A channel finishes when DAS
                    // hits zero, and the engine moves to the next one until none are left.
                    // The transfer mode picks which B-bus registers the bytes go to.
                    // --------------------------------------------------------------

                if (EN && INT_CLKF_CE) begin
                    DMA_A <= '1;
                    DMA_B <= '1;
                    DMA_DIR <= 0;

                    DMA_TRANSFER <= 0;
                    DMA_PATTERN_END <= 0;
                    if (!HDMA_RUN) begin
                        case (DS)
                            DS_IDLE : begin
                                if (MDMAEN != 8'h00) begin
                                    DMA_RUN <= 1;
                                    DMA_TRMODE_STEP <= '0;
                                    DS <= DS_TRANSFER;
                                end
                            end

                            DS_TRANSFER :  begin
                                NEXT_DAS = DAS[DMA_CH] - 1;
                                if (MDMAEN[DMA_CH]) begin
                                    case (DMAP[DMA_CH][4:3]) 
                                        2'b00 : A1T[DMA_CH] <= A1T[DMA_CH] + 1;
                                        2'b10 : A1T[DMA_CH] <= A1T[DMA_CH] - 1;
                                        default: ;
                                    endcase

                                    DAS[DMA_CH] <= NEXT_DAS;
                                    if (NEXT_DAS == 16'h0000) begin
                                        MDMAEN[DMA_CH] <= 0;
                                        DS <= DS_NEXT;
                                    end

                                    if (DMA_TRMODE_STEP == DMA_TRMODE_LEN[DMAP[DMA_CH][2:0]]) begin
                                        DMA_TRMODE_STEP <= '0;
                                        DMA_PATTERN_END <= 1;
                                    end else begin
                                        DMA_TRMODE_STEP <= DMA_TRMODE_STEP + 1;
                                    end
                                    DMA_TRANSFER <= 1;
                                    DMA_CH_LATCH <= DMA_CH;
                                    DMA_A <= {A1B[DMA_CH], A1T[DMA_CH]};
                                    DMA_B <= BBAD[DMA_CH] + DMA_TRMODE_TAB[DMAP[DMA_CH][2:0]][DMA_TRMODE_STEP];
                                    DMA_DIR <= DMAP[DMA_CH][7];
                                end else begin
                                    DS <= DS_NEXT;
                                end
                            end

                            DS_NEXT : begin
                                if (MDMAEN != 8'h00) begin
                                    DMA_TRMODE_STEP <= '0;
                                    DS <= DS_TRANSFER;
                                end else begin
                                    DMA_RUN <= 0;
                                    DS <= DS_IDLE;
                                end
                            end

                            default: ;

                        endcase
                    end

                    // --------------------------------------------------------------
                    // HDMA state machine
                    // INIT: at the start of a frame (or when a channel's line count runs
                    // out) read the next line count from the table. In indirect mode
                    // INIT_IND also reads a 2-byte pointer to the data.
                    // TRANSFER: once per scanline, send this line's bytes to the PPU for
                    // every active channel, then go back and update the line counts.
                    // --------------------------------------------------------------

                    FETCH_SCANLINE_COUNTER <= 0;
                    FETCH_IND_ADDR <= 0;
                    HDMA_TRANSFER <= 0;
                    HDMA_BUS_ACTIVE <= 0;

                    case (HDS)
                        HDS_IDLE : begin
                            if (HDMA_INIT_START && (DMA_PATTERN_END || !DMA_RUN)) begin
                                HDMA_INIT_START <= 0;
                                if ((HDMA_CH_RUN & HDMAEN) != 8'h00) begin
                                    HDMA_CH_DO <= '1;
                                    HDMA_CH_WORK <= HDMAEN;
                                    HDMA_RUN <= 1;
                                    HDS <= HDS_INIT;
                                end
                            end

                            if (HDMA_START && (DMA_PATTERN_END || ~DMA_RUN)) begin
                                HDMA_START <= 0;
                                if (HDMA_CH_EN != 8'h00) begin
                                    HDMA_CH_WORK <= HDMAEN;
                                    HDMA_RUN <= 1;
                                    HDMA_TRMODE_STEP <= '0;
                                    HDS <= HDS_TRANSFER;
                                end else if ((HDMA_CH_RUN & HDMAEN) != 8'h00) begin
                                    HDMA_CH_DO <= '1;
                                    HDMA_CH_WORK <= HDMAEN;
                                    HDMA_RUN <= 1;
                                    HDS <= HDS_INIT;
                                end
                            end
                        end

                        HDS_INIT : begin
                            MDMAEN[DMA_CH] <= 0;

                            NEXT_NTLR = NTLR[DMA_CH] - 1;
                            if ((NEXT_NTLR[6:0] == 7'b0000000) || LONG_FALLING_VBLANK) begin
                                FETCH_SCANLINE_COUNTER <= 1;

                                if (!DMAP[DMA_CH][6]) begin
                                    HDMA_CH_WORK[DMA_CH] <= 0;
                                    if (HDMA_CH_LAST) begin
                                        HDS <= HDS_INIT_END;
                                    end
                                end else begin
                                    DAS[DMA_CH] <= '0;
                                    HDMA_INIT_STEP <= 0;
                                    DMA_CH_IND <= DMA_CH;
                                    HDMA_CH_LAST_IND <= HDMA_CH_LAST;
                                    HDS <= HDS_INIT_IND;
                                end
                                if (LONG_FALLING_VBLANK) begin
                                    A2A[DMA_CH] <= A1T[DMA_CH] + 1;
                                end else begin
                                    A2A[DMA_CH] <= A2A[DMA_CH] + 1;
                                end
                            end else begin
                                NTLR[DMA_CH] <= NEXT_NTLR;
                                if (~NEXT_NTLR[7]) begin
                                    HDMA_CH_DO[DMA_CH] <= 0;
                                end

                                HDMA_CH_WORK[DMA_CH] <= 0;
                                if (HDMA_CH_LAST) begin
                                    HDS <= HDS_INIT_END;
                                end
                            end
                            HDMA_BUS_ACTIVE <= 1;
                            DMA_CH_LATCH <= DMA_CH;
                            if (LONG_FALLING_VBLANK) begin
                                DMA_A <= {A1B[DMA_CH], A1T[DMA_CH]};
                            end else begin
                                DMA_A <= {A1B[DMA_CH], A2A[DMA_CH]};
                            end
                        end
                        
                        //chunk 3b
                        HDS_INIT_IND : begin
                            if (~HDMA_INIT_STEP && HDMA_CH_LAST_IND && ~HDMA_CH_RUN[DMA_CH_IND]) begin
                                HDMA_CH_WORK[DMA_CH_IND] <= 0;
                                HDS <= HDS_INIT_END;
                            end else if (HDMA_INIT_STEP) begin
                                HDMA_CH_WORK[DMA_CH_IND] <= 0;
                                if (HDMA_CH_LAST_IND) begin
                                    HDS <= HDS_INIT_END;
                                end else begin
                                    HDS <= HDS_INIT;
                                end
                            end
                            HDMA_INIT_STEP <= ~HDMA_INIT_STEP;

                            HDMA_BUS_ACTIVE <= 1;
                            FETCH_IND_ADDR <= 1;
                            A2A[DMA_CH_IND] <= A2A[DMA_CH_IND] + 1;
                            DMA_CH_LATCH <= DMA_CH_IND;
                            DMA_A <= {A1B[DMA_CH_IND], A2A[DMA_CH_IND]};
                        end

                        HDS_INIT_END : begin
                            HDMA_RUN <= 0;
                            HDS <= HDS_IDLE;
                        end

                        HDS_TRANSFER :  begin
                            MDMAEN[DMA_CH] <= 0;

                            if (HDMA_TRMODE_STEP == DMA_TRMODE_LEN[DMAP[DMA_CH][2:0]]) begin
                                HDMA_CH_WORK[DMA_CH] <= 0;
                                if (HDMA_CH_LAST) begin
                                    HDMA_CH_DO <= '1;
                                    HDMA_CH_WORK <= HDMAEN;
                                    HDS <= HDS_INIT;
                                end else begin
                                    HDMA_TRMODE_STEP <= '0;
                                    HDS <= HDS_TRANSFER;
                                end
                            end else begin
                                HDMA_TRMODE_STEP <= HDMA_TRMODE_STEP + 1;
                            end

                            HDMA_BUS_ACTIVE <= 1;
                            HDMA_TRANSFER <= 1;
                            if (~DMAP[DMA_CH][6]) begin
                                A2A[DMA_CH] <= A2A[DMA_CH] + 1;
                            end else begin
                                DAS[DMA_CH] <= DAS[DMA_CH] + 1;
                            end
                            DMA_CH_LATCH <= DMA_CH;
                            if (~DMAP[DMA_CH][6]) begin
                                DMA_A <= {A1B[DMA_CH], A2A[DMA_CH]};
                            end else begin
                                DMA_A <= {DASB[DMA_CH], DAS[DMA_CH]};
                            end
                            DMA_B <= BBAD[DMA_CH] + DMA_TRMODE_TAB[DMAP[DMA_CH][2:0]][HDMA_TRMODE_STEP];
                            DMA_DIR <= DMAP[DMA_CH][7];
                        end 

                        default: ;
                    endcase

                    // the table read lands one cycle later: store the line count
                    // (0 ends the channel) or the low/high byte of the indirect pointer

                    if (FETCH_SCANLINE_COUNTER) begin
                        NTLR[DMA_CH_LATCH] <= DI;
                        if (DI == 8'h00) begin
                            HDMA_CH_RUN[DMA_CH_LATCH] <= 0;
                        end
                    end

                    if (FETCH_IND_ADDR) begin
                        DAS[DMA_CH_LATCH] <= {DI, DAS[DMA_CH_LATCH][15:8]};
                    end
                end
            end
        end

        // --------------------------------------------------------------
        // DMA / HDMA bus strobes
        // Sets read/write on the A-bus and B-bus for the current transfer.
        // DMA_DIR picks the direction (A to B or B to A). HDMA also does its own
        // A-bus reads to fetch line counts and indirect pointers.
        // --------------------------------------------------------------

        always_ff @(posedge CLK or negedge RST_N) begin
            if (!RST_N) begin
                DMA_A_WR <= 0; 
                DMA_A_RD <= 0;
                DMA_B_WR <= 0;
                DMA_B_RD <= 0;
                HDMA_A_WR <= 0;
                HDMA_A_RD <= 0;
                HDMA_B_WR <= 0;
                HDMA_B_RD <= 0;
            end else begin
                if (EN) begin
                    if (DMA_TRANSFER && INT_CLKR_CE) begin
                        DMA_A_WR <= DMA_DIR;
                        DMA_A_RD <= ~DMA_DIR;
                        DMA_B_WR <= ~DMA_DIR;
                        DMA_B_RD <= DMA_DIR;
                    end else if (INT_CLKF_CE) begin
                        DMA_A_WR <= 0;
                        DMA_A_RD <= 0;
                        DMA_B_WR <= 0;
                        DMA_B_RD <= 0;
                    end

                    if (HDMA_TRANSFER && INT_CLKR_CE) begin
                        HDMA_A_WR <= DMA_DIR;
                        HDMA_A_RD <= ~DMA_DIR;
                        HDMA_B_WR <= ~DMA_DIR;
                        HDMA_B_RD <= DMA_DIR;
                    end else if ((FETCH_SCANLINE_COUNTER || FETCH_IND_ADDR) && INT_CLKR_CE) begin
                        HDMA_A_WR <= 0;
                        HDMA_A_RD <= 1;
                        HDMA_B_WR <= 0;
                        HDMA_B_RD <= 0;
                    end else if (INT_CLKF_CE) begin
                        HDMA_A_WR <= 0;
                        HDMA_A_RD <= 0;
                        HDMA_B_WR <= 0;
                        HDMA_B_RD <= 0;
                    end
                end
            end
        end

        // --------------------------------------------------------------
        // Manual joypad port ($4016/$4017)
        // Writing bit 0 of $4016 drives the latch line. Each read of $4016 or
        // $4017 sends one clock pulse to that controller port.
        // --------------------------------------------------------------

        always_ff @(posedge CLK or negedge RST_N) begin
            if (~RST_N) begin
                OLD_JOY_STRB <= 0;
                OLD_JOY1_CLK <= 0;
                OLD_JOY2_CLK <= 0;   
            end else begin
                if (ENABLE && INT_CLKF_CE) begin
                    OLD_JOY1_CLK <= 0;
                    OLD_JOY2_CLK <= 0;
                    if ((P65_A[15:8] == 8'h40) && IO_SEL) begin
                        if (~P65_R_WN) begin
                            case (P65_A[7:0])
                                8'h16 : OLD_JOY_STRB <= P65_DO[0];
                                default: ;
                            endcase
                        end else begin
                            case (P65_A[7:0])
                                8'h16 : OLD_JOY1_CLK <= 1;
                                8'h17 : OLD_JOY2_CLK <= 1;
                                default: ;
                            endcase
                        end 
                    end
                end
            end
        end

        // --------------------------------------------------------------
        // Joypad auto-read
        // When enabled, at the start of vblank this latches the controllers and
        // clocks out 16 bits from each, shifting them into JOY1/JOY2 (read at
        // $4218-$421B). JOYRD_BUSY stays high while it runs so games can poll
        // $4212 to know when the data is ready. Only ports 1 and 2 are read.
        // --------------------------------------------------------------

        always_ff @(posedge CLK or negedge RST_N) begin
            if (~RST_N) begin
                JOY1_DATA     <= '0;
                JOY2_DATA     <= '0;
                JOY3_DATA     <= '0;
                JOY4_DATA     <= '0;
                JOY_POLL_CLK  <= '0;
                JOY_POLL_CNT  <= '0;
                JOY_POLL_RUN  <= 0;
                JOYRD_BUSY    <= 0;
                AUTO_JOY_STRB <= 0;
                AUTO_JOY_CLK  <= 0;
                JOY_POLL_STRB <= 0;
            end else begin
                if (ENABLE && CLK4_CE_R) begin
                    JOY_POLL_CLK <= JOY_POLL_CLK + 1;
                    if (JOY_POLL_CLK[4:0] == 5'd31) begin
                        if ((JOY_POLL_CLK[5] == 1'b1) && VBLANK && ~JOY_POLL_RUN && AUTO_JOY_EN) begin
                            JOY_POLL_RUN <= 1'b1;
                            JOY_POLL_CNT <= '0;
                        end
                        else if ((JOY_POLL_CLK[5] == 1'b1) && ~VBLANK && JOY_POLL_RUN && JOY_POLL_CNT == 5'd16) begin
                            JOY_POLL_RUN <= 1'b0;
                        end else if  (JOY_POLL_RUN && JOY_POLL_CNT <= 5'd15) begin
                            if (~JOY_POLL_STRB) begin
                                if (~JOY_POLL_CLK[5]) begin
                                    AUTO_JOY_STRB <= 1;
                                    JOYRD_BUSY <= 1;
                                end else begin
                                    AUTO_JOY_STRB <= 0;
                                    JOY_POLL_STRB <= 1;
                                end
                            end else begin
                                if (~JOY_POLL_CLK[5]) begin
                                    JOY1_DATA[15:0] <= {JOY1_DATA[14:0], ~JOY1_DI[0]};
                                    JOY2_DATA[15:0] <= {JOY2_DATA[14:0], ~JOY2_DI[0]};
                                    AUTO_JOY_CLK <= 1;
                                end else begin
                                    AUTO_JOY_CLK <= 0;
                                    JOY_POLL_CNT <= JOY_POLL_CNT + 1;
                                    if (JOY_POLL_CNT == 5'd15) begin
                                        JOYRD_BUSY <= 0;
                                        JOY_POLL_STRB <= 0;
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

    // controller latch and clock pins: manual and auto-read share them
    assign JOY_STRB = OLD_JOY_STRB | AUTO_JOY_STRB;
    assign JOY1_CLK = OLD_JOY1_CLK | AUTO_JOY_CLK;
    assign JOY2_CLK = OLD_JOY2_CLK | AUTO_JOY_CLK;
    assign SNI_JOY = '0;     

    // data out to the bus is whatever is in MDR
    assign DO = MDR;


endmodule
