#############################################################################
# board_b.xdc — Board B (MASTER: z CoM + spin) device-pin constraints.
#
# usphere-feedback-controller / WP-BD-B.  STEMlab 65-16 TI (Z20_ll),
# part xc7z020clg400-1.  Every PACKAGE_PIN below is copied verbatim from the
# authoritative board pinout (scratchpad/ref/Z20_ll_board_red_pitaya.xdc) —
# no invented pins.
#
# These constrain the WRAPPER's device ports.  board_b_top merges the 65-16 TI
# (Z20_ll) serial-LVDS io directly (WP-BD-B-IO): adc_deserial_ll de-serialises
# both ADC channels inside the top and dac_interface_ll drives the two DAC buses,
# so the device pins wire STRAIGHT to board_b_top's core ports (no BD front-end
# in between).  Device-port  ->  board_b_top core-port mapping:
#
#   ADC ch A (z-PD)   adc_data_i[lane][n,p] ->  adc_data_i[0:1] (serial lanes)
#   ADC ch B (spin)   adc_datb_i[lane][n,p] ->  adc_datb_i[0:1] (serial lanes)
#   ADC bit clk (DCO) adc_dclk_i[n,p]       ->  adc_dclk_i   (IBUFDS in top)
#   ADC frame clk(FR) adc_fclk_i[n,p]       ->  adc_fclk_i   (IBUFDS in top)
#   ADC encode clk    adc_dclk_o[n,p]       <-  adc_dclk_o   (OBUFDS in top; ADDCLKIN)
#   ADC ctrl + SPI    adc_rst/pdn/sen/sclk_o, adc_sdio_io    (static config; GATE)
#   DAC ch A (AOM/z)  dac_data_o[13:0] + dac_wrta_o  <-  dac_interface_ll ch A
#   DAC ch B (EOM)    dac_datb_o[13:0] + dac_wrtb_o  <-  dac_interface_ll ch B
#   DAISY master-out  daisy_?_o[0]    <-  daisy_p_o / daisy_n_o   (Board B = MASTER)
#   DAISY in          daisy_?_i[0]    ->  daisy_p_i / daisy_n_i
#   scope sync        out_sync_o      <-  out_sync_o (master gate strobe)
#
# NOTE: the 200 MHz IDELAYCTRL refclk and the ADC-encode clock source are BD
# clocking-wizard/MMCM outputs (not device pins) — a Vivado GATE.
#
# The Vivado bitstream build (synth/impl, WNS >= 0) is a device-machine GATE —
# prepared here, run by the human.
#############################################################################

#############################################################################
# ADC — LTC2185 serial-LVDS, DIFF_SSTL18_I.  Two channels: z-PD (A), spin-PD (B).
#############################################################################
set_property -dict {IOSTANDARD DIFF_SSTL18_I IOB TRUE} [get_ports {adc_dat?_i[*][*]}]
set_property -dict {IOSTANDARD DIFF_SSTL18_I IOB TRUE} [get_ports {adc_?clk_?[*]}]

# ADC bit/frame/data clocks
set_property PACKAGE_PIN Y6  [get_ports {adc_dclk_i[0]}] ; # ADDCLK_n
set_property PACKAGE_PIN Y7  [get_ports {adc_dclk_i[1]}] ; # ADDCLK_p
set_property PACKAGE_PIN Y8  [get_ports {adc_fclk_i[0]}] ; # ADFCLK_n
set_property PACKAGE_PIN Y9  [get_ports {adc_fclk_i[1]}] ; # ADFCLK_p
set_property PACKAGE_PIN V10 [get_ports {adc_dclk_o[0]}] ; # ADDCLKIN_n
set_property PACKAGE_PIN V11 [get_ports {adc_dclk_o[1]}] ; # ADDCLKIN_p

# Channel A serial data lanes -> z CoM photodiode
set_property PACKAGE_PIN U8  [get_ports {adc_data_i[0][0]}] ; # ADA0_n
set_property PACKAGE_PIN U9  [get_ports {adc_data_i[0][1]}] ; # ADA0_p
set_property PACKAGE_PIN Y11 [get_ports {adc_data_i[1][0]}] ; # ADA1_n
set_property PACKAGE_PIN W11 [get_ports {adc_data_i[1][1]}] ; # ADA1_p

# Channel B serial data lanes -> spin photodiode
set_property PACKAGE_PIN W8  [get_ports {adc_datb_i[0][0]}] ; # ADB0_n
set_property PACKAGE_PIN V8  [get_ports {adc_datb_i[0][1]}] ; # ADB0_p
set_property PACKAGE_PIN W9  [get_ports {adc_datb_i[1][0]}] ; # ADB1_n
set_property PACKAGE_PIN W10 [get_ports {adc_datb_i[1][1]}] ; # ADB1_p

# ADC control + SPI config (bring the LTC2185 out of reset / configure)
set_property -dict {IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 8 PACKAGE_PIN T17} [get_ports adc_rst_o]   ; # ADC_RESET
set_property -dict {IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 8 PACKAGE_PIN Y14} [get_ports adc_pdn_o]   ; # ADC_PDN
set_property -dict {IOSTANDARD LVCMOS18 SLEW SLOW DRIVE 8 PACKAGE_PIN V5 } [get_ports adc_sen_o]   ; # ADC_SEN
set_property -dict {IOSTANDARD LVCMOS18 SLEW SLOW DRIVE 8 PACKAGE_PIN Y12} [get_ports adc_sclk_o]  ; # ADC_SCLK
set_property -dict {IOSTANDARD LVCMOS18 SLEW SLOW DRIVE 8 PACKAGE_PIN Y13} [get_ports adc_sdio_io] ; # ADC_SDIO

#############################################################################
# DAC — dual 14-bit parallel buses, LVCMOS33.  A = AOM/piezo (z), B = EOM (spin).
#############################################################################
set_property -dict {IOSTANDARD LVCMOS33 SLEW FAST DRIVE 8 IOB TRUE} [get_ports {dac_wrt?_o}]
set_property -dict {IOSTANDARD LVCMOS33 SLEW FAST DRIVE 8 IOB TRUE} [get_ports {dac_dat?_o[*]}]

set_property -dict {IOSTANDARD LVCMOS33 PACKAGE_PIN U18} [get_ports dac_clk_i ] ; # FPGA-DAC_CLK
set_property -dict {IOSTANDARD LVCMOS33 PACKAGE_PIN R19} [get_ports dac_wrta_o] ; # DAC_WRT1 (ch A)
set_property -dict {IOSTANDARD LVCMOS33 PACKAGE_PIN T20} [get_ports dac_wrtb_o] ; # DAC_WRT2 (ch B)

# DAC channel A -> z AOM / piezo drive
set_property PACKAGE_PIN M19 [get_ports {dac_data_o[0]}]  ; # DDA0
set_property PACKAGE_PIN M20 [get_ports {dac_data_o[1]}]  ; # DDA1
set_property PACKAGE_PIN L19 [get_ports {dac_data_o[2]}]  ; # DDA2
set_property PACKAGE_PIN L20 [get_ports {dac_data_o[3]}]  ; # DDA3
set_property PACKAGE_PIN K19 [get_ports {dac_data_o[4]}]  ; # DDA4
set_property PACKAGE_PIN J19 [get_ports {dac_data_o[5]}]  ; # DDA5
set_property PACKAGE_PIN J20 [get_ports {dac_data_o[6]}]  ; # DDA6
set_property PACKAGE_PIN H20 [get_ports {dac_data_o[7]}]  ; # DDA7
set_property PACKAGE_PIN G19 [get_ports {dac_data_o[8]}]  ; # DDA8
set_property PACKAGE_PIN G20 [get_ports {dac_data_o[9]}]  ; # DDA9
set_property PACKAGE_PIN F19 [get_ports {dac_data_o[10]}] ; # DDA10
set_property PACKAGE_PIN F20 [get_ports {dac_data_o[11]}] ; # DDA11
set_property PACKAGE_PIN D20 [get_ports {dac_data_o[12]}] ; # DDA12
set_property PACKAGE_PIN D19 [get_ports {dac_data_o[13]}] ; # DDA13

# DAC channel B -> spin EOM drive
set_property PACKAGE_PIN P18 [get_ports {dac_datb_o[0]}]  ; # DDB0
set_property PACKAGE_PIN R18 [get_ports {dac_datb_o[1]}]  ; # DDB1
set_property PACKAGE_PIN R17 [get_ports {dac_datb_o[2]}]  ; # DDB2
set_property PACKAGE_PIN Y17 [get_ports {dac_datb_o[3]}]  ; # DDB3
set_property PACKAGE_PIN Y18 [get_ports {dac_datb_o[4]}]  ; # DDB4
set_property PACKAGE_PIN W18 [get_ports {dac_datb_o[5]}]  ; # DDB5
set_property PACKAGE_PIN Y19 [get_ports {dac_datb_o[6]}]  ; # DDB6
set_property PACKAGE_PIN U19 [get_ports {dac_datb_o[7]}]  ; # DDB7
set_property PACKAGE_PIN V20 [get_ports {dac_datb_o[8]}]  ; # DDB8
set_property PACKAGE_PIN W20 [get_ports {dac_datb_o[9]}]  ; # DDB9
set_property PACKAGE_PIN V18 [get_ports {dac_datb_o[10]}] ; # DDB10
set_property PACKAGE_PIN W19 [get_ports {dac_datb_o[11]}] ; # DDB11
set_property PACKAGE_PIN U20 [get_ports {dac_datb_o[12]}] ; # DDB12
set_property PACKAGE_PIN T19 [get_ports {dac_datb_o[13]}] ; # DDB13

#############################################################################
# DAISY / SATA — multi-board trigger sync.  Board B is MASTER (drives OUT).
# IN pins constrained too (retransmit / 3+ board daisy-chain hooks).
#############################################################################
set_property -dict {IOSTANDARD DIFF_SSTL18_I IOB TRUE} [get_ports {daisy_?_o[*]}]
set_property -dict {IOSTANDARD DIFF_SSTL18_I IOB TRUE} [get_ports {daisy_?_i[*]}]

set_property PACKAGE_PIN V6  [get_ports {daisy_p_o[0]}] ; # DAISY_IO0_P (MASTER out)
set_property PACKAGE_PIN W6  [get_ports {daisy_n_o[0]}] ; # DAISY_IO0_N
set_property PACKAGE_PIN U7  [get_ports {daisy_p_o[1]}] ; # DAISY_IO1_P
set_property PACKAGE_PIN V7  [get_ports {daisy_n_o[1]}] ; # DAISY_IO1_N
set_property PACKAGE_PIN T5  [get_ports {daisy_p_i[0]}] ; # DAISY_IO2_P
set_property PACKAGE_PIN U5  [get_ports {daisy_n_i[0]}] ; # DAISY_IO2_N
set_property PACKAGE_PIN T9  [get_ports {daisy_p_i[1]}] ; # DAISY_IO3_P
set_property PACKAGE_PIN U10 [get_ports {daisy_n_i[1]}] ; # DAISY_IO3_N

# DAISY-IN is asynchronous to the local fabric clock (driven by the far board's
# gate boundary); the 2-FF ASYNC_REG synchroniser in sync_io.v handles the CDC.
set_false_path -from [get_ports {daisy_p_i[0]}] -to [all_clocks]

#############################################################################
# Sync / scope output
#############################################################################
set_property -dict {IOSTANDARD LVCMOS33 PACKAGE_PIN Y16} [get_ports out_sync_o] ; # master gate strobe

#############################################################################
# Clock constraints
#############################################################################
create_clock -period 8.000 -name adc_dclk [get_ports {adc_dclk_i[1]}]
create_clock -period 8.000 -name dac_clk  [get_ports dac_clk_i]
create_clock -period 4.000 -name rx_clk   [get_ports {daisy_p_i[1]}]
