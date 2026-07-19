`timescale 1ns / 1ps
//
// sim_xil_stubs.v — behavioural stand-ins for the Xilinx 7-series UNISIM
// primitives instantiated by the vendored RedPitaya ADC front-end
// (rp_adc/adc366x_top.sv, rp_adc/red_pitaya_pll_ll.sv) and by adc_frontend_ll.v.
//
// FOR ICARUS SMOKE-ELABORATION ONLY (see elaborate.sh). This file is compiled
// exclusively on the iverilog command line and is deliberately NOT added to the
// Vivado project (create_project.tcl) — synthesis binds the true UNISIM cells,
// which is where the real IO/serdes/PLL behaviour comes from.
//
// These models are functional placeholders, NOT timing- or behaviour-accurate:
//   * BUFR does not divide (its BUFR_DIVIDE is accepted and ignored)
//   * ISERDESE2 does not deserialize
//   * PLLE2_ADV does not multiply/divide — every output is the input clock
// The purpose is to prove the STRUCTURE (ports, widths, connectivity) of the
// real RTL elaborates; the functional proof is the on-hardware bring-up GATE.
//
// ODDR lives in sim_primitives.v (used by dac_interface_ll) and is not repeated
// here — the two files are compiled together.

// ---------------------------------------------------------------- IO buffers
module IBUF #(parameter IBUF_LOW_PWR = "TRUE", parameter IOSTANDARD = "DEFAULT")
    (output wire O, input wire I);
    assign O = I;
endmodule

module IBUFDS #(parameter DIFF_TERM = "FALSE", parameter IBUF_LOW_PWR = "TRUE",
                parameter IOSTANDARD = "DEFAULT")
    (output wire O, input wire I, input wire IB);
    // Differential receiver: the true (p) leg carries the logic value.
    assign O = I;
    wire _unused = &{1'b0, IB};
endmodule

module IBUFGDS #(parameter DIFF_TERM = "FALSE", parameter IBUF_LOW_PWR = "TRUE",
                 parameter IOSTANDARD = "DEFAULT")
    (output wire O, input wire I, input wire IB);
    assign O = I;
    wire _unused = &{1'b0, IB};
endmodule

module OBUFDS #(parameter IOSTANDARD = "DEFAULT", parameter SLEW = "SLOW")
    (output wire O, output wire OB, input wire I);
    assign O  =  I;
    assign OB = ~I;
endmodule

// ------------------------------------------------------------- clock buffers
module BUFG (output wire O, input wire I);
    assign O = I;
endmodule

module BUFIO (output wire O, input wire I);
    assign O = I;
endmodule

// NOTE: BUFR_DIVIDE is accepted and IGNORED — this stub passes the clock
// through undivided. The real BUFR divides the ADC bit clock by 4 to make the
// parallel (word) clock; do not read timing meaning into an iverilog run.
module BUFR #(parameter BUFR_DIVIDE = "BYPASS", parameter SIM_DEVICE = "7SERIES")
    (output wire O, input wire I, input wire CE, input wire CLR);
    assign O = I;
    wire _unused = &{1'b0, CE, CLR};
endmodule

// ------------------------------------------------------------- input delay
module IDELAYE2 #(
    parameter CINVCTRL_SEL          = "FALSE",
    parameter DELAY_SRC             = "IDATAIN",
    parameter HIGH_PERFORMANCE_MODE = "FALSE",
    parameter IDELAY_TYPE           = "FIXED",
    parameter IDELAY_VALUE          = 0,
    parameter PIPE_SEL              = "FALSE",
    parameter REFCLK_FREQUENCY      = 200.0,
    parameter SIGNAL_PATTERN        = "DATA"
)(
    output wire [4:0] CNTVALUEOUT,
    output wire       DATAOUT,
    input  wire       C, CE, CINVCTRL,
    input  wire [4:0] CNTVALUEIN,
    input  wire       DATAIN, IDATAIN, INC, LD, LDPIPEEN, REGRST
);
    // Zero-delay pass-through; the tap value simply echoes back.
    assign DATAOUT     = IDATAIN;
    assign CNTVALUEOUT = CNTVALUEIN;
    wire _unused = &{1'b0, C, CE, CINVCTRL, DATAIN, INC, LD, LDPIPEEN, REGRST};
endmodule

module IDELAYCTRL (output wire RDY, input wire REFCLK, input wire RST);
    // Real cell needs ~L cycles of a 200 MHz REFCLK to assert RDY.
    assign RDY = ~RST;
    wire _unused = &{1'b0, REFCLK};
endmodule

// ------------------------------------------------------------------ ISERDES
// Structural stub: correct ports/widths, NO deserialization. The real
// ISERDESE2 (DDR, DATA_WIDTH=8, NETWORKING, IOBDELAY="IFD") does the work.
module ISERDESE2 #(
    parameter DATA_RATE         = "DDR",
    parameter DATA_WIDTH        = 4,
    parameter DYN_CLKDIV_INV_EN = "FALSE",
    parameter DYN_CLK_INV_EN    = "FALSE",
    parameter INIT_Q1 = 1'b0, parameter INIT_Q2 = 1'b0,
    parameter INIT_Q3 = 1'b0, parameter INIT_Q4 = 1'b0,
    parameter INTERFACE_TYPE    = "MEMORY",
    parameter IOBDELAY          = "NONE",
    parameter NUM_CE            = 2,
    parameter OFB_USED          = "FALSE",
    parameter SERDES_MODE       = "MASTER",
    parameter SRVAL_Q1 = 1'b0, parameter SRVAL_Q2 = 1'b0,
    parameter SRVAL_Q3 = 1'b0, parameter SRVAL_Q4 = 1'b0
)(
    output wire O,
    output reg  Q1, Q2, Q3, Q4, Q5, Q6, Q7, Q8,
    output wire SHIFTOUT1, SHIFTOUT2,
    input  wire BITSLIP, CE1, CE2, CLKDIVP,
    input  wire CLK, CLKB, CLKDIV, OCLK, OCLKB,
    input  wire DYNCLKDIVSEL, DYNCLKSEL,
    input  wire D, DDLY, OFB, RST,
    input  wire SHIFTIN1, SHIFTIN2
);
    assign O         = 1'b0;
    assign SHIFTOUT1 = 1'b0;
    assign SHIFTOUT2 = 1'b0;
    initial {Q1,Q2,Q3,Q4,Q5,Q6,Q7,Q8} = 8'h0;
    always @(posedge CLKDIV or posedge RST) begin
        if (RST) {Q1,Q2,Q3,Q4,Q5,Q6,Q7,Q8} <= 8'h0;
        else     {Q1,Q2,Q3,Q4,Q5,Q6,Q7,Q8} <= {8{DDLY}};
    end
    wire _unused = &{1'b0, BITSLIP, CE1, CE2, CLKDIVP, CLK, CLKB, OCLK, OCLKB,
                     DYNCLKDIVSEL, DYNCLKSEL, D, OFB, SHIFTIN1, SHIFTIN2};
endmodule

// ------------------------------------------------------------------ PLLE2_ADV
// Structural stub: every CLKOUT is the input clock, LOCKED is tied high after
// reset. The real cell's VCO=1000 MHz / per-output dividers + phases are what
// generate the 500 MHz ADDCLKIN, the -45 deg 125 MHz, and the 250 MHz.
module PLLE2_ADV #(
    parameter BANDWIDTH          = "OPTIMIZED",
    parameter COMPENSATION       = "ZHOLD",
    parameter DIVCLK_DIVIDE      = 1,
    parameter CLKFBOUT_MULT      = 5,
    parameter CLKFBOUT_PHASE     = 0.000,
    parameter CLKOUT0_DIVIDE     = 1, parameter CLKOUT0_PHASE = 0.000, parameter CLKOUT0_DUTY_CYCLE = 0.5,
    parameter CLKOUT1_DIVIDE     = 1, parameter CLKOUT1_PHASE = 0.000, parameter CLKOUT1_DUTY_CYCLE = 0.5,
    parameter CLKOUT2_DIVIDE     = 1, parameter CLKOUT2_PHASE = 0.000, parameter CLKOUT2_DUTY_CYCLE = 0.5,
    parameter CLKOUT3_DIVIDE     = 1, parameter CLKOUT3_PHASE = 0.000, parameter CLKOUT3_DUTY_CYCLE = 0.5,
    parameter CLKOUT4_DIVIDE     = 1, parameter CLKOUT4_PHASE = 0.000, parameter CLKOUT4_DUTY_CYCLE = 0.5,
    parameter CLKOUT5_DIVIDE     = 1, parameter CLKOUT5_PHASE = 0.000, parameter CLKOUT5_DUTY_CYCLE = 0.5,
    parameter CLKIN1_PERIOD      = 0.000,
    parameter CLKIN2_PERIOD      = 0.000,
    parameter REF_JITTER1        = 0.010,
    parameter REF_JITTER2        = 0.010,
    parameter STARTUP_WAIT       = "FALSE"
)(
    output wire        CLKFBOUT,
    output wire        CLKOUT0, CLKOUT1, CLKOUT2, CLKOUT3, CLKOUT4, CLKOUT5,
    output wire        LOCKED,
    output wire [15:0] DO,
    output wire        DRDY,
    input  wire        CLKFBIN, CLKIN1, CLKIN2, CLKINSEL,
    input  wire [6:0]  DADDR,
    input  wire        DCLK, DEN,
    input  wire [15:0] DI,
    input  wire        DWE, PWRDWN, RST
);
    assign CLKFBOUT = CLKIN1;
    assign CLKOUT0  = CLKIN1;
    assign CLKOUT1  = CLKIN1;
    assign CLKOUT2  = CLKIN1;
    assign CLKOUT3  = CLKIN1;
    assign CLKOUT4  = CLKIN1;
    assign CLKOUT5  = CLKIN1;
    assign LOCKED   = ~RST;
    assign DO       = 16'h0;
    assign DRDY     = 1'b0;
    wire _unused = &{1'b0, CLKFBIN, CLKIN2, CLKINSEL, DADDR, DCLK, DEN, DI, DWE, PWRDWN};
endmodule
