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
# ADC serial-LVDS clocks (DIFF_SSTL18_I, IOB TRUE)
#   adc_dclk_i_p/_n = ADC DCO RETURNED to the FPGA (Y7 p / Y6 n) = the ISERDES
#                bit clock. An INPUT — it is not derived from any PLL output.
#   adc_fclk_i_p/_n = frame/word clock, carried as serial lane 0 (Y9 p / Y8 n)
#   adc_dclk_o_p/_n = ADDCLKIN, the clock the FPGA GENERATES and sends to the ADC
#                (V11 p / V10 n), driven by the OBUFDS inside adc_frontend_ll
############################################################################
set_property -dict {IOSTANDARD DIFF_SSTL18_I  IOB TRUE} [get_ports [list adc_dclk_i_p adc_dclk_i_n adc_fclk_i_p adc_fclk_i_n adc_dclk_o_p adc_dclk_o_n]]

set_property PACKAGE_PIN Y6  [get_ports adc_dclk_i_n] ; # ADDCLK_n
set_property PACKAGE_PIN Y7  [get_ports adc_dclk_i_p] ; # ADDCLK_p
set_property PACKAGE_PIN Y8  [get_ports adc_fclk_i_n] ; # ADFCLK_n
set_property PACKAGE_PIN Y9  [get_ports adc_fclk_i_p] ; # ADFCLK_p
set_property PACKAGE_PIN V10 [get_ports adc_dclk_o_n] ; # ADDCLKIN_n
set_property PACKAGE_PIN V11 [get_ports adc_dclk_o_p] ; # ADDCLKIN_p

# Returned-DCO bit clock. Period taken VERBATIM from the reference
# (ref/Z20_ll_board_red_pitaya.xdc: create_clock -period 8.000 -name adc_dclk
# [get_ports {adc_dclk_i[1]}]). Measure it at bring-up before trusting any
# timing number derived from it.
create_clock -name adc_dclk -period 8.000 [get_ports adc_dclk_i_p]
# NOTE: adc_fclk is NOT a create_clock any more. On the real 65-16 it is a serial
# DATA lane into the ISERDES bank (lane 0 of adc_dat_p_in), not a capture clock —
# the deserializer uses it as the bitslip alignment pattern. Declaring it as a
# clock described a front-end that does not exist.
#
# Three asynchronous domains: the PS fabric clock (clk_fpga_0, 125 MHz), the PS
# IDELAYCTRL reference (clk_fpga_1, 200 MHz), the board oscillator + everything the
# front-end PLL makes from it (dac_clk), and the ADC's returned DCO (adc_dclk).
# The measurement->control handoff out of the deserializer is the single CDC.
# -include_generated_clocks is essential on dac_clk: the front-end PLL's outputs
# (500 MHz ADDCLKIN, 125 MHz -45 deg, 250 MHz) are auto-derived generated clocks
# and must travel with their master, not fall outside every group.
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks clk_fpga_0] \
    -group [get_clocks -include_generated_clocks clk_fpga_1] \
    -group [get_clocks -include_generated_clocks dac_clk] \
    -group [get_clocks -include_generated_clocks adc_dclk]

# Lock-in demod multicycle: the NCO phase + I/Q mix/accumulate integrate only on the
# adc_stb (62.5 MS/s => every other 125 MHz cycle), so the accumulators' intra-fabric
# paths (phase -> sine-LUT -> multiply -> 64-bit add) have a 2-cycle budget, not 1.
# (adc_sample arrives from the async ISERDES domain and is already excluded above.)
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
# ADC serial-LVDS data lanes (2 per channel; DIFF_SSTL18_I, IOB TRUE)
#   ch A (x) : ADA0 = U9 p / U8 n ,  ADA1 = W11 p / Y11 n   -> adc_data_i_0/1_p/n
#   ch B (y) : ADB0 = V8 p / W8 n ,  ADB1 = W10 p / W9 n    -> adc_datb_i_0/1_p/n
# Each pair goes straight into the IBUFDS[4:0] array inside adc_frontend_ll (with
# the frame clock as lane 0) — there is no BD buffer in front of them.
############################################################################
set_property -dict {IOSTANDARD DIFF_SSTL18_I  IOB TRUE} [get_ports [list adc_data_i_0_p adc_data_i_0_n adc_data_i_1_p adc_data_i_1_n adc_datb_i_0_p adc_datb_i_0_n adc_datb_i_1_p adc_datb_i_1_n]]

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
foreach lane {adc_data_i_0 adc_data_i_1 adc_datb_i_0 adc_datb_i_1 adc_fclk_i} {
    set lane_ports [get_ports [list ${lane}_p ${lane}_n]]
    set_input_delay -clock [get_clocks adc_dclk] -clock_fall -min -add_delay 0.000 $lane_ports
    set_input_delay -clock [get_clocks adc_dclk] -clock_fall -max -add_delay 0.300 $lane_ports
    set_input_delay -clock [get_clocks adc_dclk]              -min -add_delay 0.000 $lane_ports
    set_input_delay -clock [get_clocks adc_dclk]              -max -add_delay 0.300 $lane_ports
}

############################################################################
# ADC control + SPI config (idle in the PL; a real SPI master is a BD gate)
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
