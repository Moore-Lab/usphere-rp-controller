# board_a.xdc — Board A (SLAVE) pin constraints.
# STEMlab 65-16 TI (Z20_ll), part xc7z020clg400-1.
#
# Pins are taken VERBATIM from the authoritative Z20_ll pinout
# (ref/Z20_ll_board_red_pitaya.xdc). No invented pins.
#
# These constraints apply to the external ports of the block-design wrapper
# (system_wrapper) created by create_block_design.tcl; the wrapper port names
# below match the create_bd_port names there, which now pass the RAW differential
# ADC pins straight into board_a_top -> adc_frontend_ll.
#
# 65-16 TI ADC front-end (WP-ADC-FE): the receive chain is RedPitaya's proven
# Z20_ll chain in RTL (adc_frontend_ll.v + rp_adc/*), which owns every IO buffer,
# the PLL, IDELAYCTRL and the ISERDES bank. The BD contains NO ADC buffers or MMCM.
# The ADC diff pairs are DIFF_SSTL18_I; the DAC buses are LVCMOS33.
#
# The key 65-16 fact these constraints encode: dac_clk_i (U18) is an INPUT — the
# board's 125 MHz oscillator. The PLL turns it into the 500 MHz ADDCLKIN the FPGA
# drives INTO the ADC, and only then does the ADC return DCO/frame/data. U18 is
# NOT a forwarded output (the old dac_clk_o constraint drove it against the
# oscillator and is deleted).

############################################################################
# Board oscillator — FPGA-DAC_CLK, 125 MHz LVCMOS33 INPUT (U18).
# PLL source for the whole ADC front-end.
############################################################################
set_property -dict {IOSTANDARD LVCMOS33  PACKAGE_PIN U18} [get_ports dac_clk_i] ; # FPGA-DAC_CLK
create_clock -name dac_clk -period 8.000 [get_ports dac_clk_i]

############################################################################
# ADC serial-LVDS clocks (DIFF_SSTL18_I; NO IOB TRUE -- these feed IDELAYE2/ISERDESE2,
# not IOB flops; Vivado rejected it with Place 30-722 x14 on the last build)
#   adc_dclk_i_p/_n = ADC DCO RETURNED to the FPGA (Y7 p / Y6 n) = the ISERDES
#                bit clock. An INPUT — it is not derived from any PLL output.
#   adc_fclk_i_p/_n = frame/word clock, carried as serial lane 0 (Y9 p / Y8 n)
#   adc_dclk_o_p/_n = ADDCLKIN, the clock the FPGA GENERATES and sends to the ADC
#                (V11 p / V10 n), driven by the OBUFDS inside adc_frontend_ll
############################################################################
set_property -dict {IOSTANDARD DIFF_SSTL18_I} [get_ports [list adc_dclk_i_p adc_dclk_i_n adc_fclk_i_p adc_fclk_i_n adc_dclk_o_p adc_dclk_o_n]]

set_property PACKAGE_PIN Y6  [get_ports adc_dclk_i_n] ; # ADDCLK_n
set_property PACKAGE_PIN Y7  [get_ports adc_dclk_i_p] ; # ADDCLK_p
set_property PACKAGE_PIN Y8  [get_ports adc_fclk_i_n] ; # ADFCLK_n
set_property PACKAGE_PIN Y9  [get_ports adc_fclk_i_p] ; # ADFCLK_p
set_property PACKAGE_PIN V10 [get_ports adc_dclk_o_n] ; # ADDCLKIN_n
set_property PACKAGE_PIN V11 [get_ports adc_dclk_o_p] ; # ADDCLKIN_p

# Returned-DCO bit clock = 250 MHz (4.000 ns). This is MEASURED, not assumed, and
# it DELIBERATELY DEVIATES from the reference's 8.000.
#
#   Fs was measured on the board (192.168.8.137): a 100 kHz tone captured at
#   decimation 1 under RedPitaya's own bitstream gives 625.000 samples/period, so
#   Fs = 62.5000 MS/s EXACTLY (as INTERFACES §8 and the host's tw_for_hz assume).
#   Arithmetic from there: 2-wire/16-bit mode => 2 data lanes per channel => 8 bits
#   per lane per sample; ISERDESE2 in DDR captures 2 bits per DCO period => 4 DCO
#   periods per sample => DCO = 4 x 62.5 MHz = 250 MHz. The BUFR /4 word clock is
#   then 62.5 MHz = exactly one sample per word-clock cycle = Fs. Self-consistent.
#
#   RedPitaya's Z20_ll_board_red_pitaya.xdc:205 declares 8.000. That is harmless in
#   THEIR flow — their ISERDES inputs are IDELAY-tuned empirically, not closed by
#   static timing. For us copying it would be actively dangerous: the BUFR-derived
#   word-clock domain would analyse as 31.25 MHz and every capture-domain path would
#   be handed a 2x slack gift, i.e. constraints that close in the tool and fail on
#   silicon. Do not "restore" 8.000 to match the reference.
create_clock -name adc_dclk -period 4.000 [get_ports adc_dclk_i_p]
# NOTE: adc_fclk is NOT a create_clock any more. On the real 65-16 it is a serial
# DATA lane into the ISERDES bank (lane 0 of adc_dat_p_in), not a capture clock —
# the deserializer uses it as the bitslip alignment pattern. Declaring it as a
# clock described a front-end that does not exist.
#
# Four asynchronous domains: the PS fabric clock (clk_fpga_0, 125 MHz), the PS
# IDELAYCTRL reference (clk_fpga_3, 200 MHz), the board oscillator + everything the
# front-end PLL makes from it (dac_clk), and the ADC's returned DCO (adc_dclk).
#
# clk_fpga_3, NOT clk_fpga_1. The PS FCLK rates are fixed by the RedPitaya BOOT
# configuration, not by this bitstream, and were measured on the board as
# fclk0=125, fclk1=250, fclk2=50, fclk3=200 MHz. IDELAYCTRL was originally fed from
# FCLK_CLK1 on the assumption that the BD's 200 MHz request took effect; it does not,
# so it received 250 MHz -- outside the valid REFCLK range -- and RDY never asserted.
# The measurement->control handoff out of the deserializer is the single CDC.
# -include_generated_clocks is essential on dac_clk: the front-end PLL's outputs
# (500 MHz ADDCLKIN, 125 MHz -45 deg, 250 MHz) are auto-derived generated clocks
# and must travel with their master, not fall outside every group.
# -include_generated_clocks is equally essential on adc_dclk: adc366x_top's BUFR /4
# (and the BUFG behind par_clk_o) auto-derive the 62.5 MHz word clock from it, and
# that word clock is the SOURCE domain of the measurement CDC below.
# >>> MOVED to board_a_timing.xdc (implementation-only). The PS7 clocks
# (clk_fpga_0 / clk_fpga_3) do not exist while SYNTHESIS reads this file, so
# set_clock_groups here matched nothing and was silently discarded
# (CRITICAL WARNING 12-4739 / WARNING 12-627) in every build to date.

############################################################################
# MEASUREMENT CDC: ADC word clock (62.5 MHz, adc_dclk/4) -> fabric (125 MHz).
#
# adc_frontend_ll section 7 crosses this boundary with a ping-pong data buffer
# plus a 2-FF-synchronised toggle. The clock-group statement above already makes
# these paths untimed; the exceptions below add back the ONLY two things that
# actually have to be enforced for the handshake to be sound. (set_max_delay
# -datapath_only is a path-specific exception and takes precedence over the
# asynchronous clock group for the paths it covers.)
#
# 1. Bound the data-bus skew. Timeline, from the word-clock edge that writes a
#    buffer (t = 0): the fabric synchroniser costs up to 3 fabric edges, so the
#    capture register clocks at t <= 24 ns; ping-pong means that buffer is not
#    rewritten until t = 32 ns. The usable budget is therefore 32 - 24 = 8 ns, so
#    constrain the bus to one fabric clock period, 8.000 ns. This is comfortably
#    under one word period (16 ns) as required, and it stops the router from
#    stretching one bit of the bus past the point where the buffer turns over.
#    NOTE: the destination is given as a CLOCK, not a cell list. The adc_a/adc_b capture
#    registers are absorbed during optimisation and match NO cell-name pattern -- verified
#    on the routed checkpoint: 0 hits for *u_adc_fe/adc_?_reg*, while wc_buf?_reg matched 64.
#    The previous revision used a -to cell filter, so Vivado silently applied nothing
#    (CRITICAL WARNING 12-4739) and this bus went unconstrained while timing still
#    reported WNS >= 0. Constraining to the destination clock is the robust idiom.
# >>> MOVED to board_a_timing.xdc (implementation-only): references clk_fpga_0.

# 2. False-path the first synchroniser stage. tog_s1 samples the asynchronous
#    word-clock toggle and is EXPECTED to go metastable; tog_s2 resolves it. The
#    ASYNC_REG attribute in the RTL keeps the pair in one slice.

# Same treatment for the IDELAYCTRL reset synchroniser: rstn_ref_s1 samples the
# fabric-domain rst_n into the 200 MHz IDELAYCTRL reference domain so that
# IDELAYCTRL.RST is released SYNCHRONOUSLY to REFCLK (UG471), after >= 60 ns of
# assertion. Its first stage is an intentional async capture.

# Lock-in demod multicycle: the NCO phase + I/Q mix/accumulate integrate only on the
# adc_stb (62.5 MS/s => every other 125 MHz cycle), so the accumulators' intra-fabric
# paths (phase -> sine-LUT -> multiply -> 64-bit add) have a 2-cycle budget, not 1.
# The 62.5 MS/s figure is the MEASURED Fs (see the adc_dclk comment above), so
# STROBE_DIV=2 against the 125 MHz fabric is exact. Note adc_sample is now a
# FABRIC-domain signal — adc_frontend_ll resynchronises it — so this is an ordinary
# intra-clock multicycle, not a cross-domain exception.
set_multicycle_path 2 -setup -to [get_pins -hierarchical -filter {NAME =~ *u_lockin/acc_i_reg[*]/D}]
set_multicycle_path 1 -hold  -to [get_pins -hierarchical -filter {NAME =~ *u_lockin/acc_i_reg[*]/D}]
set_multicycle_path 2 -setup -to [get_pins -hierarchical -filter {NAME =~ *u_lockin/acc_q_reg[*]/D}]
set_multicycle_path 1 -hold  -to [get_pins -hierarchical -filter {NAME =~ *u_lockin/acc_q_reg[*]/D}]

# The lock-in window length gate_cycles_com is a SW-written config register, constant
# during acquisition (you restart the gate after changing it). Its paths into the
# real-time gate/accumulator logic are quasi-static -> relax to multicycle.
set_multicycle_path 2 -setup -from [get_cells -hierarchical -filter {NAME =~ *u_regs/gate_cycles_com_reg_reg[*]}]
set_multicycle_path 1 -hold  -from [get_cells -hierarchical -filter {NAME =~ *u_regs/gate_cycles_com_reg_reg[*]}]

############################################################################
# ADC serial-LVDS data lanes (2 per channel; DIFF_SSTL18_I; NO IOB TRUE -- see above)
#   ch A (x) : ADA0 = U9 p / U8 n ,  ADA1 = W11 p / Y11 n   -> adc_data_i_0/1_p/n
#   ch B (y) : ADB0 = V8 p / W8 n ,  ADB1 = W10 p / W9 n    -> adc_datb_i_0/1_p/n
# Each pair goes straight into the IBUFDS[4:0] array inside adc_frontend_ll (with
# the frame clock as lane 0) — there is no BD buffer in front of them.
############################################################################
set_property -dict {IOSTANDARD DIFF_SSTL18_I} [get_ports [list adc_data_i_0_p adc_data_i_0_n adc_data_i_1_p adc_data_i_1_n adc_datb_i_0_p adc_datb_i_0_n adc_datb_i_1_p adc_datb_i_1_n]]

set_property PACKAGE_PIN U8  [get_ports adc_data_i_0_n] ; # ADA0_n
set_property PACKAGE_PIN U9  [get_ports adc_data_i_0_p] ; # ADA0_p
set_property PACKAGE_PIN Y11 [get_ports adc_data_i_1_n] ; # ADA1_n
set_property PACKAGE_PIN W11 [get_ports adc_data_i_1_p] ; # ADA1_p
set_property PACKAGE_PIN W8  [get_ports adc_datb_i_0_n] ; # ADB0_n
set_property PACKAGE_PIN V8  [get_ports adc_datb_i_0_p] ; # ADB0_p
set_property PACKAGE_PIN W9  [get_ports adc_datb_i_1_n] ; # ADB1_n
set_property PACKAGE_PIN W10 [get_ports adc_datb_i_1_p] ; # ADB1_p

# Source-synchronous input delays for the 5 serial lanes, referenced to the ADC's
# returned DCO. Values taken VERBATIM from ref/Z20_ll_board_red_pitaya.xdc
# (0.000 min / 0.300 max, both edges — the lanes are DDR).
# >>> MOVED to board_a_timing.xdc: the ADC serial lanes are declared UNTIMED
# there (deliberately -- capture is established at run time by the IDELAY tap
# and the frame bitslip search, which static timing cannot model). The
# acceptance check for this interface is adc_diag.py on hardware.

############################################################################
# ADC control + SPI.
#   adc_rst_o (T17) is ACTIVE HIGH — measured on hardware; board_a_top drives 0
#   (reset deasserted). Authority: red_pitaya_top_ll.sv:349.
#   SEN/SCLK/SDIO are idle BY DESIGN: this bitstream contains no SPI master. The
#   AD3663 is configured during the v0.94-overlay handoff (scripts/adc_reconfig.sh)
#   and retains that configuration — provided adc_rst_o stays 0.
############################################################################
set_property -dict {IOSTANDARD LVCMOS33  SLEW SLOW  DRIVE 8  PACKAGE_PIN T17} [get_ports adc_rst_o]  ; # ADC_RESET
set_property -dict {IOSTANDARD LVCMOS33  SLEW SLOW  DRIVE 8  PACKAGE_PIN Y14} [get_ports adc_pdn_o]  ; # ADC_PDN
set_property -dict {IOSTANDARD LVCMOS18  SLEW SLOW  DRIVE 8  PACKAGE_PIN V5 } [get_ports adc_sen_o]  ; # ADC_SEN
set_property -dict {IOSTANDARD LVCMOS18  SLEW SLOW  DRIVE 8  PACKAGE_PIN Y12} [get_ports adc_sclk_o] ; # ADC_SCLK
set_property -dict {IOSTANDARD LVCMOS18  SLEW SLOW  DRIVE 8  PACKAGE_PIN Y13} [get_ports adc_sdio_io] ; # ADC_SDIO

############################################################################
# DAC dual parallel bus (dac_interface_ll; LVCMOS33)
#   x drive -> ch A dac_data_o[13:0] + dac_wrta_o (R19)
#   y drive -> ch B dac_datb_o[13:0] + dac_wrtb_o (T20)
#   (There is NO dac_clk_o. U18 / FPGA-DAC_CLK is the dac_clk_i INPUT constrained
#   at the top of this file — the board oscillator. Driving it as an output
#   contended with the oscillator.)
############################################################################
set_property -dict {IOSTANDARD LVCMOS33  SLEW FAST  DRIVE 8  IOB TRUE} [get_ports {dac_wrt?_o}]
set_property -dict {IOSTANDARD LVCMOS33  SLEW FAST  DRIVE 8  IOB TRUE} [get_ports {dac_dat?_o[*]}]

set_property -dict {IOSTANDARD LVCMOS33  PACKAGE_PIN R19} [get_ports dac_wrta_o] ; # DAC_WRT1
set_property -dict {IOSTANDARD LVCMOS33  PACKAGE_PIN T20} [get_ports dac_wrtb_o] ; # DAC_WRT2

set_property PACKAGE_PIN M19 [get_ports {dac_data_o[0]}] ; # DDA0
set_property PACKAGE_PIN M20 [get_ports {dac_data_o[1]}] ; # DDA1
set_property PACKAGE_PIN L19 [get_ports {dac_data_o[2]}] ; # DDA2
set_property PACKAGE_PIN L20 [get_ports {dac_data_o[3]}] ; # DDA3
set_property PACKAGE_PIN K19 [get_ports {dac_data_o[4]}] ; # DDA4
set_property PACKAGE_PIN J19 [get_ports {dac_data_o[5]}] ; # DDA5
set_property PACKAGE_PIN J20 [get_ports {dac_data_o[6]}] ; # DDA6
set_property PACKAGE_PIN H20 [get_ports {dac_data_o[7]}] ; # DDA7
set_property PACKAGE_PIN G19 [get_ports {dac_data_o[8]}] ; # DDA8
set_property PACKAGE_PIN G20 [get_ports {dac_data_o[9]}] ; # DDA9
set_property PACKAGE_PIN F19 [get_ports {dac_data_o[10]}] ; # DDA10
set_property PACKAGE_PIN F20 [get_ports {dac_data_o[11]}] ; # DDA11
set_property PACKAGE_PIN D20 [get_ports {dac_data_o[12]}] ; # DDA12
set_property PACKAGE_PIN D19 [get_ports {dac_data_o[13]}] ; # DDA13

set_property PACKAGE_PIN P18 [get_ports {dac_datb_o[0]}] ; # DDB0
set_property PACKAGE_PIN R18 [get_ports {dac_datb_o[1]}] ; # DDB1
set_property PACKAGE_PIN R17 [get_ports {dac_datb_o[2]}] ; # DDB2
set_property PACKAGE_PIN Y17 [get_ports {dac_datb_o[3]}] ; # DDB3
set_property PACKAGE_PIN Y18 [get_ports {dac_datb_o[4]}] ; # DDB4
set_property PACKAGE_PIN W18 [get_ports {dac_datb_o[5]}] ; # DDB5
set_property PACKAGE_PIN Y19 [get_ports {dac_datb_o[6]}] ; # DDB6
set_property PACKAGE_PIN U19 [get_ports {dac_datb_o[7]}] ; # DDB7
set_property PACKAGE_PIN V20 [get_ports {dac_datb_o[8]}] ; # DDB8
set_property PACKAGE_PIN W20 [get_ports {dac_datb_o[9]}] ; # DDB9
set_property PACKAGE_PIN V18 [get_ports {dac_datb_o[10]}] ; # DDB10
set_property PACKAGE_PIN W19 [get_ports {dac_datb_o[11]}] ; # DDB11
set_property PACKAGE_PIN U20 [get_ports {dac_datb_o[12]}] ; # DDB12
set_property PACKAGE_PIN T19 [get_ports {dac_datb_o[13]}] ; # DDB13

# DDR write strobes are generated by the ODDR in dac_interface_ll (see the ref
# generated-clock constraints for dac_wrta_o / dac_wrtb_o on the device build).

############################################################################
# DAISY / S1-S2 multi-board trigger sync — Board A is the SLAVE.
# Two-pair [1:0] buses per the Z20_ll reference (constraints/red_pitaya.xdc):
# the 65-16 TI Daisy_IO exposes TWO TX pairs + TWO RX pairs, so sync_io and the
# top present daisy_p/n_o[1:0] and daisy_p/n_i[1:0]. Pair [0] is the active
# trigger pair — the slave recovers Board B's gate boundary on RX pair [0]
# (DAISY_IO2); pair [1] is the reserved daisy-clock pair (TX idled by sync_io,
# RX unused). Real DAISY pins, DIFF_SSTL18_I:
#   daisy_p_o[0]/n_o[0]  V6 / W6   DAISY_IO0  TX0 (idle on slave)
#   daisy_p_o[1]/n_o[1]  U7 / V7   DAISY_IO1  TX1 (reserved — idled)
#   daisy_p_i[0]/n_i[0]  T5 / U5   DAISY_IO2  RX0 (trigger — active)
#   daisy_p_i[1]/n_i[1]  T9 / U10  DAISY_IO3  RX1 (reserved)
############################################################################
set_property PACKAGE_PIN V6  [get_ports {daisy_p_o[0]}]
set_property PACKAGE_PIN W6  [get_ports {daisy_n_o[0]}]
set_property PACKAGE_PIN U7  [get_ports {daisy_p_o[1]}]
set_property PACKAGE_PIN V7  [get_ports {daisy_n_o[1]}]
set_property PACKAGE_PIN T5  [get_ports {daisy_p_i[0]}]
set_property PACKAGE_PIN U5  [get_ports {daisy_n_i[0]}]
set_property PACKAGE_PIN T9  [get_ports {daisy_p_i[1]}]
set_property PACKAGE_PIN U10 [get_ports {daisy_n_i[1]}]
set_property IOSTANDARD DIFF_SSTL18_I [get_ports {daisy_p_o[*] daisy_n_o[*] daisy_p_i[*] daisy_n_i[*]}]

# DAISY-IN is asynchronous to the local fabric clock (driven by Board B's
# free-running gate). sync_io's 2-FF ASYNC_REG synchroniser handles the CDC;
# tell timing not to try to time the cross-clock input path. Both RX pairs are
# covered ([1] is reserved but constrained so the wildcard stays legal).
set_false_path -from [get_ports {daisy_p_i[*]}] -to [all_clocks]
set_false_path -from [get_ports {daisy_n_i[*]}] -to [all_clocks]

############################################################################
# Status LEDs — real LED pins, LVCMOS33
############################################################################
set_property PACKAGE_PIN F16 [get_ports {led_o[0]}]
set_property PACKAGE_PIN F17 [get_ports {led_o[1]}]
set_property PACKAGE_PIN G15 [get_ports {led_o[2]}]
set_property PACKAGE_PIN H15 [get_ports {led_o[3]}]
set_property PACKAGE_PIN K14 [get_ports {led_o[4]}]
set_property PACKAGE_PIN G14 [get_ports {led_o[5]}]
set_property PACKAGE_PIN J15 [get_ports {led_o[6]}]
set_property PACKAGE_PIN J14 [get_ports {led_o[7]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led_o[*]}]

############################################################################
# BOARD CLOCK-GENERATOR CONTROL — pins verbatim from the Z20_ll reference
# (Z20_ll_board_red_pitaya.xdc:127-130).
#
# These configure the on-board generator that produces the 125 MHz on U18
# (dac_clk_i), which is the reference for the ENTIRE ADC front-end PLL. The
# earlier revisions of this design did not have these ports at all, so the
# generator was left unconfigured: U18 carried nothing, the front-end PLL never
# locked, adc_en (gated on lock) never asserted, and every ADC sample read
# exactly 0. Confirmed on hardware — adc_debug_status = 0x02, i.e.
# idelay_ready = 1 (IDELAYCTRL fine) but pll_locked = 0.
############################################################################
set_property IOSTANDARD LVCMOS33 [get_ports clk_sel_o]
set_property IOSTANDARD LVCMOS33 [get_ports pll_hi_o]
set_property IOSTANDARD LVCMOS33 [get_ports pll_lo_o]
set_property PACKAGE_PIN V17 [get_ports clk_sel_o] ; # CLK_SEL  (driven Hi-Z)
set_property PACKAGE_PIN U17 [get_ports pll_hi_o]  ; # PLL_HI
set_property PACKAGE_PIN V15 [get_ports pll_lo_o]  ; # PLL_LO

############################################################################
# Forbid a global buffer on the 500 MHz ADDCLKIN net.
#
# Vivado auto-inserts a BUFG on PLL clock outputs. A 7-series BUFG has a MINIMUM
# PERIOD of 2.155 ns (~464 MHz); ADDCLKIN is 500 MHz, so the clock the FPGA sends
# the ADC was being driven through a buffer ~8% past its rated limit -- the only
# pulse-width failure in the design:
#     Min Period  BUFG/I  Required 2.155  Actual 2.000  Slack -0.155
# The ADC cannot serialise anything without ADDCLKIN, and hardware shows exactly
# that: with the PLL locked and adc_en asserted, bitslip_churn is frozen at 0 and
# dv_level = 0 -- the word clock never starts, i.e. no DCO ever comes back.
#
# The RTL attribute (* CLOCK_BUFFER_TYPE = "NONE" *) on the receiving wire did NOT
# work: the buffer is inserted INSIDE the vendored red_pitaya_pll_ll module
# (u_adc_fe/i_pll/), so the attribute sat on the wrong side of the hierarchy. The
# vendored file must stay byte-identical, so constrain the net from here instead.
# VERIFY THIS APPLIED: grep the build log for 12-4739 / "No valid object" on this
# line, and confirm pll_adc_dclk_BUFG_inst is absent from the routed design.
############################################################################
set_property CLOCK_BUFFER_TYPE NONE [get_nets -hierarchical -filter {NAME =~ *u_adc_fe/i_pll/clk_dclk}]
