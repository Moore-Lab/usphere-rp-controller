# board_a_timing.xdc — Board A timing exceptions. IMPLEMENTATION ONLY.
#
# WHY THIS FILE EXISTS (and is separate from board_a.xdc):
# Every constraint here references a clock created by the block design's PS7
# (clk_fpga_0 / clk_fpga_3) or a cell inside it. Those clocks DO NOT EXIST while
# synthesis reads the constraint set, so when these statements lived in board_a.xdc
# Vivado emitted
#     CRITICAL WARNING [Vivado 12-4739] set_clock_groups: No valid object(s) found
#     WARNING [Vivado 12-627] No clocks matched 'clk_fpga_0'
# and applied NOTHING — silently. The asynchronous clock groups had therefore never
# taken effect in any Board A build, including ones whose WNS we accepted as evidence.
# create_project.tcl adds this file with USED_IN_SYNTHESIS false so it is processed
# only in implementation, where the PS7 clocks are real.
#
# VERIFY, do not assume: after a build, grep the log for 12-4739 / 12-627 and run
# report_exceptions. A timing number is only as meaningful as the constraints that
# actually applied.

############################################################################
# Asynchronous clock domains.
#   clk_fpga_0 (125 MHz) : PS fabric + AXI + the whole control datapath
#   clk_fpga_3 (200 MHz) : PS IDELAYCTRL reference. FCLK_CLK3, NOT CLK1 — the PS
#                          FCLK rates come from the RedPitaya BOOT config, not this
#                          bitstream, and fclk1 measures 250 MHz on the board.
#   dac_clk    (125 MHz) : U18 board oscillator + everything the front-end PLL
#                          derives from it (500 MHz ADDCLKIN, 250 MHz, 125 MHz -45)
#   adc_dclk   (250 MHz) : the ADC's RETURNED DCO + adc366x_top's BUFR /4 word clock
# -include_generated_clocks is essential on the last two: the PLL and BUFR outputs
# are auto-derived and must travel with their master rather than fall outside every
# group. The word clock is the SOURCE domain of the measurement CDC below.
############################################################################
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks clk_fpga_0] \
    -group [get_clocks -include_generated_clocks clk_fpga_3] \
    -group [get_clocks -include_generated_clocks dac_clk] \
    -group [get_clocks -include_generated_clocks adc_dclk]

############################################################################
# MEASUREMENT CDC: ADC word clock (62.5 MHz, adc_dclk/4) -> fabric (125 MHz).
# adc_frontend_ll section 7 crosses it with a ping-pong data buffer plus a 2-FF
# synchronised toggle. The clock groups above make these paths untimed; the two
# exceptions below add back the only things that must actually be enforced.
#
# Bound the data-bus skew. From the word-clock edge that writes a buffer (t=0): the
# fabric synchroniser costs up to 3 fabric edges, so capture clocks at t <= 24 ns,
# and ping-pong means that buffer is not rewritten until t = 32 ns. Budget = 8 ns.
#
# The destination is a CLOCK, not a cell list: the adc_a/adc_b capture registers are
# absorbed during optimisation and match NO cell-name pattern (verified on the routed
# checkpoint — 0 hits for *u_adc_fe/adc_?_reg*, while wc_buf?_reg matched 64). An
# earlier revision used a -to cell filter, so this bus was silently unconstrained.
set_max_delay -datapath_only 8.000 \
    -from [get_cells -hierarchical -filter {NAME =~ *u_adc_fe/wc_buf?_reg[*]}] \
    -to   [get_clocks clk_fpga_0]

# First synchroniser stages are EXPECTED to go metastable; the second resolves them.
# ASYNC_REG in the RTL keeps each pair in one slice.
set_false_path -to [get_cells -hierarchical -filter {NAME =~ *u_adc_fe/tog_s1_reg}]
set_false_path -to [get_cells -hierarchical -filter {NAME =~ *u_adc_fe/rstn_ref_s1_reg}]
set_false_path -to [get_cells -hierarchical -filter {NAME =~ *u_adc_fe/dbg_*_s1_reg*}]

############################################################################
# ADC serial lanes: NOT closed by static timing, deliberately.
#
# The five lanes (4 data + frame) are captured by ISERDESE2 through IDELAYE2 with
# IOBDELAY="IFD". The sampling point is established AT RUN TIME: the IDELAY tap is
# loaded from SER_DDLY and the frame lane drives adc366x_top's fabric bitslip search,
# which barrel-shifts until the frame reads 8'hFF/8'h00. Static timing has no model
# of the calibrated tap, so any set_input_delay here is an invented number that makes
# the report look precise while measuring nothing.
#
# We inherited RedPitaya's placeholder values (0.000 min / 0.300 max, both edges).
# Those were harmless in their flow — but only because Vivado never applied ours: the
# constraints sat inside a 'foreach', which .xdc does not support (Designutils 20-1307),
# so all 20 were skipped. Unrolling them made them real and immediately produced
# WHS = -1.825 ns on adc_data_i_1_p -> ISERDESE2/DDLY. That violation is an artefact of
# fictitious constraints against a 4.000 ns clock, not a silicon defect.
#
# So constrain them honestly: declare the paths untimed and state what DOES verify them.
# THE ACCEPTANCE CHECK FOR THIS INTERFACE IS EMPIRICAL, ON HARDWARE:
#     python3 fpga/board_a/adc_diag.py     -> must report HEALTHY
#     python3 fpga/board_a/bringup_loopback.py <ip>  -> all four shape checks PASS
# Do not "fix" a future hold violation here by inventing tighter numbers; if capture
# fails, the lever is the IDELAY tap (SER_DDLY) and the lane inversion mask (SER_INV),
# tuned against adc_diag.py — not the timing report.
############################################################################
set_false_path -from [get_ports [list \
    adc_data_i_0_p adc_data_i_0_n adc_data_i_1_p adc_data_i_1_n \
    adc_datb_i_0_p adc_datb_i_0_n adc_datb_i_1_p adc_datb_i_1_n \
    adc_fclk_i_p   adc_fclk_i_n]]
