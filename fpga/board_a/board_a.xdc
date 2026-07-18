# board_a.xdc — Board A (SLAVE) pin constraints.
# STEMlab 65-16 TI (Z20_ll), part xc7z020clg400-1.
#
# Pins are taken VERBATIM from the authoritative Z20_ll pinout
# (ref/Z20_ll_board_red_pitaya.xdc). No invented pins.
#
# These constraints apply to the external ports of the block-design wrapper
# (system_wrapper) created by create_block_design.tcl; the wrapper port names
# below match the create_bd_port names there, which in turn feed board_a_top.
#
# GATE — 65-16 TI I/O front-end (see board_a_top.v header):
#   The reused framework io blocks (adc_interface, dac_interface) are the 125-14
#   models — a PARALLEL 14-bit ADC bus and an INTERLEAVED single-bus AD9767 DAC.
#   The real 65-16 TI has (a) a SERIAL-LVDS 16-bit ADC (two LVDS data lanes per
#   channel + frame/bit clocks, requiring an ISERDES deserializer) and (b) a DUAL
#   parallel DAC (separate ch-A/ch-B buses, per-channel write strobes, no
#   interleave-select/reset). Retargeting those two io blocks + adding the ADC
#   deserializer is a framework/device gate (WP-ADCFS + a DAC sibling). Until then
#   the ADC-data pins live in the commented "65-16 ADC front-end" section below
#   (real pins, not yet wired to a parallel bus), and two reused-interface DAC
#   control signals with no native 65-16 pin are parked on spare EXP GPIO.
#   Everything that maps cleanly to a real pin (ADC diff clock, DAC data, DAISY
#   slave pair, LEDs) is constrained normally.

############################################################################
# ADC differential clock  (drives the 125 MHz fabric clock via IBUFDS/BUFG
# in the block design)  — real pins adc_dclk_i[1]=Y7(p) / adc_dclk_i[0]=Y6(n)
############################################################################
set_property PACKAGE_PIN Y7 [get_ports adc_clk_p]
set_property PACKAGE_PIN Y6 [get_ports adc_clk_n]
set_property IOSTANDARD DIFF_SSTL18_I [get_ports adc_clk_p]
set_property IOSTANDARD DIFF_SSTL18_I [get_ports adc_clk_n]
create_clock -name adc_clk -period 8.000 [get_ports adc_clk_p]

############################################################################
# 65-16 ADC front-end (2 ADC in) — DEVICE GATE (serial-LVDS, needs ISERDES)
#
# The real 65-16 ADC data arrives as differential LVDS lanes (DIFF_SSTL18_I),
# NOT a parallel bus. The reused adc_interface consumes a parallel 14-bit bus
# (adc_dat_a/adc_dat_b), which on this board is the OUTPUT of a deserializer
# that is not yet in the reusable framework. The real data/frame/bit-clock
# pins are recorded here so the gate rework (WP-ADCFS + deserializer) can wire
# them straight in. They are intentionally left unassigned to a top-level bus
# until that block exists.
#
#   ADC-A data lanes : ADA0 = U9(p)/U8(n) ,  ADA1 = W11(p)/Y11(n)
#   ADC-B data lanes : ADB0 = V8(p)/W8(n) ,  ADB1 = W10(p)/W9(n)
#   ADC frame clock  : adc_fclk_i = Y9(p)/Y8(n)
#   ADC bit clock out: adc_dclk_o = V11(p)/V10(n)
# (All DIFF_SSTL18_I, IOB TRUE — see ref/Z20_ll_board_red_pitaya.xdc lines 21-35.)
############################################################################

############################################################################
# DAC data  (2 DAC out) — reused interleaved bus mapped to the real ch-A
# parallel DAC pins dac_data_o[13:0].  LVCMOS33.
############################################################################
set_property PACKAGE_PIN M19 [get_ports {dac_dat[0]}]
set_property PACKAGE_PIN M20 [get_ports {dac_dat[1]}]
set_property PACKAGE_PIN L19 [get_ports {dac_dat[2]}]
set_property PACKAGE_PIN L20 [get_ports {dac_dat[3]}]
set_property PACKAGE_PIN K19 [get_ports {dac_dat[4]}]
set_property PACKAGE_PIN J19 [get_ports {dac_dat[5]}]
set_property PACKAGE_PIN J20 [get_ports {dac_dat[6]}]
set_property PACKAGE_PIN H20 [get_ports {dac_dat[7]}]
set_property PACKAGE_PIN G19 [get_ports {dac_dat[8]}]
set_property PACKAGE_PIN G20 [get_ports {dac_dat[9]}]
set_property PACKAGE_PIN F19 [get_ports {dac_dat[10]}]
set_property PACKAGE_PIN F20 [get_ports {dac_dat[11]}]
set_property PACKAGE_PIN D20 [get_ports {dac_dat[12]}]
set_property PACKAGE_PIN D19 [get_ports {dac_dat[13]}]
set_property IOSTANDARD LVCMOS33 [get_ports {dac_dat[*]}]

# DAC control:
#   dac_wrt   -> DAC_WRT1 (dac_wrta_o) R19  — real
#   dac_clk_o -> FPGA-DAC_CLK (dac_clk_i) U18 — real (forwarded fabric clock)
set_property PACKAGE_PIN R19 [get_ports dac_wrt]
set_property PACKAGE_PIN U18 [get_ports dac_clk_o]
set_property IOSTANDARD LVCMOS33 [get_ports {dac_wrt dac_clk_o}]

# dac_sel / dac_rst are artifacts of the reused INTERLEAVED (125-14) dac_interface
# and have NO native 65-16 pin (the 65-16 dual DAC uses dac_wrtb_o instead of a
# select, and has no data reset). Parked on spare EXP GPIO so the gate build is
# constrained; the 65-16 dual-DAC rework removes them. Real EXP pins DIO0_P/N.
set_property PACKAGE_PIN G17 [get_ports dac_sel]
set_property PACKAGE_PIN G18 [get_ports dac_rst]
set_property IOSTANDARD LVCMOS33 [get_ports {dac_sel dac_rst}]

############################################################################
# DAISY / S1-S2 multi-board trigger sync — Board A is the SLAVE.
# sync_io ports daisy_p_i/n_i receive Board B's gate boundary; daisy_p_o/n_o
# is the (idle on slave) output pair. Real DAISY pins, DIFF_SSTL18_I:
#   DAISY_IO0 out pair : V6(p) / W6(n)
#   DAISY_IO2 in  pair : T5(p) / U5(n)
############################################################################
set_property PACKAGE_PIN V6 [get_ports daisy_p_o]
set_property PACKAGE_PIN W6 [get_ports daisy_n_o]
set_property PACKAGE_PIN T5 [get_ports daisy_p_i]
set_property PACKAGE_PIN U5 [get_ports daisy_n_i]
set_property IOSTANDARD DIFF_SSTL18_I [get_ports daisy_p_o]
set_property IOSTANDARD DIFF_SSTL18_I [get_ports daisy_n_o]
set_property IOSTANDARD DIFF_SSTL18_I [get_ports daisy_p_i]
set_property IOSTANDARD DIFF_SSTL18_I [get_ports daisy_n_i]

# DAISY-IN is asynchronous to the local fabric clock (driven by Board B's
# free-running gate). sync_io's 2-FF ASYNC_REG synchroniser handles the CDC;
# tell timing not to try to time the cross-clock input path.
set_false_path -from [get_ports daisy_p_i] -to [all_clocks]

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
