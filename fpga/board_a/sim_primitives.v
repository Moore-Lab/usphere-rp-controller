`timescale 1ns / 1ps
//
// sim_primitives.v — behavioural stubs for Xilinx UNISIM primitives, for
// iverilog SMOKE-ELABORATION ONLY (see elaborate.sh).
//
// The reused framework RTL instantiates a handful of Xilinx hard primitives:
//   * dac_interface.v : ODDR (forwarded DAC clock)
//   * sync_io.v       : IBUFDS / OBUFDS (guarded behind `ifdef SIM` -> plain
//                       wires, so they are NOT needed when compiling with -DSIM)
//
// iverilog has no built-in model for these, so a design that instantiates them
// fails to elaborate. Vivado uses the real UNISIMs; this file is added ONLY to
// the iverilog command line and is never part of the synthesis project.
//
// ODDR here is a minimal functional model — enough to elaborate and to smoke-run;
// it is NOT a timing-accurate DDR model.

module ODDR #(
    parameter DDR_CLK_EDGE = "OPPOSITE_EDGE",
    parameter INIT         = 1'b0,
    parameter SRTYPE       = "SYNC"
)(
    output reg Q,
    input  wire C,
    input  wire CE,
    input  wire D1,
    input  wire D2,
    input  wire R,
    input  wire S
);
    initial Q = INIT;
    always @(posedge C) begin
        if (R)       Q <= 1'b0;
        else if (S)  Q <= 1'b1;
        else if (CE) Q <= D1;
    end
    always @(negedge C) begin
        if (!R && !S && CE) Q <= D2;
    end
endmodule
