`timescale 1ns / 1ps

// sim_io_primitives_ll.v — BEHAVIORAL model of the Xilinx 7-series ODDR output
// DDR register, for Icarus elaboration/simulation of Board B's 65-16 TI (Z20_ll)
// dual-DAC path (rtl/io/dac_interface_ll.v).
//
// WHY THIS FILE EXISTS
// --------------------
// rtl/io/dac_interface_ll.v instantiates ODDR unconditionally (the DAC write
// strobes are DDR clocks forwarded via ODDR). Unlike the ADC deserializer's
// SERDES primitives — which are modeled in rtl/io/sim_primitives_ll.v — the
// framework ships no behavioral ODDR, so Icarus cannot elaborate the dual-DAC
// driver without one. This board-local model supplies just that. (The ADC-side
// ISERDESE2/IDELAYE2/IDELAYCTRL come from rtl/io/sim_primitives_ll.v; this file
// is the DAC-side companion and lives with Board B because the DAC path is what
// board_b_top instantiates.)
//
// The IBUFDS/OBUFDS that convert the differential ADC data/clock device pins are
// NOT modeled here: board_b_top selects a plain single-ended assign under -DSIM
// (the same pattern rtl/infra/sync_io.v uses for its daisy IBUFDS/OBUFDS), so no
// buffer model is needed for elaboration.
//
// COMPILE / SELECTION CONTRACT (mirrors rtl/io/sim_primitives_ll.v)
// -----------------------------------------------------------------
//   * Icarus (simulation): compile this file WITH -DSIM. It defines a module
//     literally named ODDR, so dac_interface_ll.v's UNCHANGED instantiations
//     bind to this behavioral model.
//   * Vivado (synthesis, GATE): do NOT add this file to the project. The same
//     instantiations bind to the real unisim ODDR. The `ifdef SIM guard makes
//     this file define nothing if it is ever compiled without -DSIM, so it is
//     harmless even if accidentally included.
//
// GATE — NOT VALIDATED HERE (Vivado + on-hardware bring-up)
// --------------------------------------------------------
// The real ODDR's exact edge placement (DDR_CLK_EDGE), IOB packing, and the
// phase of the strobe clock relative to the DAC data are set at Vivado
// synthesis + bring-up against the DAC datasheet. This model only reproduces
// enough behaviour (D1 on the rising edge, D2 on the falling edge) for the DAC
// strobe datapath to elaborate and toggle in Icarus.

`ifdef SIM
module ODDR #(
    parameter DDR_CLK_EDGE = "OPPOSITE_EDGE",
    parameter INIT         = 1'b0,
    parameter SRTYPE       = "SYNC"
)(
    output reg  Q,
    input  wire C,
    input  wire CE,
    input  wire D1,
    input  wire D2,
    input  wire R,
    input  wire S
);
    initial Q = INIT;
    // D1 presented on the rising CLK edge, D2 on the falling edge (SAME_EDGE /
    // OPPOSITE_EDGE distinction is not modeled — not needed for elaboration).
    always @(posedge C) begin
        if (R)        Q <= 1'b0;
        else if (S)   Q <= 1'b1;
        else if (CE)  Q <= D1;
    end
    always @(negedge C) begin
        if (!R && !S && CE) Q <= D2;
    end
endmodule
`endif
