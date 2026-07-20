//
// red_pitaya_pll_ll.sv — (c) Red Pitaya, from RedPitaya-FPGA Release-2025.2, vendored for the
// STEMlab 65-16 TI ADC front-end.  Kept VERBATIM (see rp_adc/README note in
// fpga/board_a/adc_frontend_ll.v) — do not refactor; upstream is the reference.
//
// *** ONE DELIBERATE DEVIATION FROM UPSTREAM — the only one in this directory. ***
// A single synthesis attribute is added on the clk_dclk output port:
//     (* CLOCK_BUFFER_TYPE = "NONE" *)
// Nothing else is changed; the logic is byte-identical to upstream.
//
// WHY. clk_dclk is CLKOUT0 = 500 MHz and leaves the FPGA as ADDCLKIN, the clock the ADC
// needs before it will serialise anything. Vivado auto-inserts a BUFG on PLL clock outputs
// and did so here, but a 7-series BUFG has a MINIMUM PERIOD of 2.155 ns (~464 MHz), so the
// buffer ran ~8% past its rated limit — the design's only pulse-width failure:
//     Min Period  BUFG/I  Required 2.155  Actual 2.000  Slack -0.155
// On hardware this shows as diagnostic case D: with pll_locked=1, idelay_ready=1 and
// adc_en=1, bitslip_churn stays frozen at 0 and dv_level=0 — the word clock never starts,
// i.e. no DCO ever comes back, i.e. the ADC is not being clocked.
//
// WHY IT IS HERE AND NOT IN OUR OWN CODE. Two less invasive attempts BOTH failed silently:
//   1. (* CLOCK_BUFFER_TYPE = "NONE" *) on the receiving wire in adc_frontend_ll.v — the
//      buffer is inserted INSIDE this module, so the attribute was on the wrong side of the
//      hierarchy boundary and had no effect.
//   2. set_property CLOCK_BUFFER_TYPE NONE on the net in board_a.xdc — applied nothing, with
//      no warning; pll_adc_dclk_BUFG_inst survived and the design was bit-identical.
// Neither failure was announced by the tool, so both were caught only by re-checking the
// implemented design. The attribute has to sit on the port in the module that drives it.
//
// If this file is ever re-vendored from upstream, THIS ATTRIBUTE MUST BE RE-APPLIED or the
// ADC silently stops capturing. Upstream drives OBUFDS straight off CLKOUT0
// (red_pitaya_top_ll.sv:295), which is the same intent expressed structurally.
//
/**
 * @brief Red Pitaya PLL module.
 *
 * @Author Matej Oblak
 *
 * (c) Red Pitaya  http://www.redpitaya.com
 *
 * This part of code is written in Verilog hardware description language (HDL).
 * Please visit http://en.wikipedia.org/wiki/Verilog
 * for more details on the language used herein.
 */

module red_pitaya_pll_ll (
  // inputs
  input  logic clk       ,  // clock
  input  logic rstn      ,  // reset - active low
  // output clocks
  (* CLOCK_BUFFER_TYPE = "NONE" *)          // DEVIATION from upstream — see header
  output logic clk_dclk  ,  // ADC DCO clock (500 MHz -> ADDCLKIN; must NOT get a BUFG)
  output logic clk_adc   ,  // ADC clock - system
  output logic clk_dac_1x,  // DAC clock
  output logic clk_dac_1p,  // DAC clock - 90 phase
  output logic clk_ser   ,  // fast serial clock
  output logic clk_pdm   ,  // PDM clock
  // status outputs
  output logic pll_locked
);

logic clk_fb;
`define DAC_CLK_PHASE -180
`define PHASE_OFFSET -45

PLLE2_ADV #(
   .BANDWIDTH            ("OPTIMIZED"),
   .COMPENSATION         ("ZHOLD"    ),
   .DIVCLK_DIVIDE        ( 1         ),
   .CLKFBOUT_MULT        ( 8         ),
   .CLKFBOUT_PHASE       ( 0.000     ),
   .CLKOUT0_DIVIDE       ( 2         ), // 500 MHz
   .CLKOUT0_PHASE        ( 0.000     ),
   .CLKOUT0_DUTY_CYCLE   ( 0.5       ),
   .CLKOUT1_DIVIDE       ( 8         ), // 125 MHz
   //.CLKOUT1_PHASE        ( 0.000     ),
   .CLKOUT1_PHASE        ( -45.000     ),
   .CLKOUT1_DUTY_CYCLE   ( 0.5       ),
   .CLKOUT2_DIVIDE       ( 8         ), // 125 MHz -90 deg
   .CLKOUT2_PHASE        ( -90.000   ),
   .CLKOUT2_DUTY_CYCLE   ( 0.5       ),
   .CLKOUT3_DIVIDE       ( 8         ), // 125 MHz -135 deg
   .CLKOUT3_PHASE        ( `DAC_CLK_PHASE + `PHASE_OFFSET ),
   //.CLKOUT3_PHASE        (-135.000   ),
   .CLKOUT3_DUTY_CYCLE   ( 0.5       ),
   .CLKOUT4_DIVIDE       ( 4         ), // 4->250MHz, 2->500MHz
   .CLKOUT4_PHASE        ( 0.000     ),
   .CLKOUT4_DUTY_CYCLE   ( 0.5       ),
   .CLKOUT5_DIVIDE       ( 4         ), // 250 MHz
   .CLKOUT5_PHASE        ( 0.000     ),
   .CLKOUT5_DUTY_CYCLE   ( 0.5       ),
   .CLKIN1_PERIOD        ( 8.000     ),
   .REF_JITTER1          ( 0.010     )
) pll (
   // Output clocks
   .CLKFBOUT     (clk_fb    ),
   .CLKOUT0      (clk_dclk  ),
   .CLKOUT1      (clk_adc   ),
   .CLKOUT2      (clk_dac_1x),
   .CLKOUT3      (clk_dac_1p),
   .CLKOUT4      (clk_ser   ),
   .CLKOUT5      (clk_pdm   ),
   // Input clock control
   .CLKFBIN      (clk_fb    ),
   .CLKIN1       (clk       ),
   .CLKIN2       (1'b0      ),
   // Tied to always select the primary input clock
   .CLKINSEL     (1'b1 ),
   // Ports for dynamic reconfiguration
   .DADDR        (7'h0 ),
   .DCLK         (1'b0 ),
   .DEN          (1'b0 ),
   .DI           (16'h0),
   .DO           (     ),
   .DRDY         (     ),
   .DWE          (1'b0 ),
   // Other control and status signals
   .LOCKED       (pll_locked),
   .PWRDWN       (1'b0      ),
   .RST          (!rstn     )
);

endmodule
