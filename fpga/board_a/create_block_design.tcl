# create_block_design.tcl — Board A (SLAVE) block design.
#
# Wraps the structural top board_a_top as a single module cell and adds the
# platform IP the reusable RTL cannot contain: the Zynq PS, the AXI
# interconnect, the processor reset, and the streaming BRAM (blk_mem_gen) with
# its AXI BRAM controller for host RB reads.
#
# AXI address map (from PS view):
#   0x40000000  board_a_top/S_AXI  (register bank, 4K)
#   0x40010000  streaming BRAM     (32K; 1024 records x 7 x 4 = 28672 bytes)
#
# Clocking:
#   ps_0/FCLK_CLK0 = 125 MHz -> fabric + AXI + board_a_top/clk.  VERIFIED WORKING
#     ON HARDWARE (register magic reads back 0xdeadbeef) — do not move the fabric
#     onto any ADC-derived clock again.
#   ps_0/FCLK_CLK3 = 200 MHz -> board_a_top/idelay_refclk (the IDELAYCTRL
#     reference the ISERDES input delays need in order to calibrate at all).
#
# WP-ADC-FE — WHAT MOVED OUT OF THIS FILE:
#   The ADC front-end is now RedPitaya's proven Z20_ll chain, living entirely in
#   RTL (fpga/board_a/adc_frontend_ll.v + the vendored fpga/board_a/rp_adc/*).
#   It instantiates its OWN IBUF/IBUFDS/IBUFGDS/OBUFDS, its own PLL (PLLE2_ADV),
#   IDELAYCTRL and ISERDES bank. So the BD no longer contains — and MUST NOT
#   re-add — the ADC IBUFDS (util_ds_buf) cells, the xlconcat lane combiners, or
#   the adc_mmcm (clk_wiz). The raw differential ADC pins and the U18 board
#   oscillator (dac_clk_i) are passed straight through as BD ports.
#
#   dac_clk_i (U18) is an INPUT here. It is the 125 MHz board oscillator and the
#   only clock that exists before the ADC is configured; the front-end PLL turns
#   it into the 500 MHz ADDCLKIN that makes the AD366x serialize. The previous
#   revision drove U18 as an output (dac_clk_o) — that port is gone.

set bd_name "system"

if {[llength [get_bd_designs -quiet $bd_name]] > 0} {
    current_bd_design $bd_name
    delete_bd_design $bd_name
}
create_bd_design $bd_name
current_bd_design $bd_name

# ============================================================================
# Zynq Processing System (7020) — the source of BOTH fabric clocks.
#
# THE PS CLOCK RATES BELOW ARE NOT SET BY THIS BITSTREAM. On Zynq the FCLK
# frequencies come from the PS boot configuration (FSBL / device tree). We hot-load our
# bitstream into a running RedPitaya Linux, so the live rates are whatever RedPitaya's
# boot established; the PCW_*_FREQMHZ properties here are only documentation plus what
# static timing analyses. They MUST match the measured values:
#     fclk0 = 124999999 Hz (125 MHz)    fclk1 = 249999998 Hz (250 MHz)
#     fclk2 =  50000000 Hz ( 50 MHz)    fclk3 = 199999998 Hz (200 MHz)
#   (/sys/kernel/debug/clk/fclk*/clk_rate on 192.168.8.137)
# This is why the IDELAYCTRL reference is FCLK_CLK3 and NOT FCLK_CLK1: it was originally
# wired to FCLK_CLK1 with the BD asking for 200 MHz, but that clock actually runs at
# 250 MHz here -- outside IDELAYCTRL's valid REFCLK range -- so RDY never asserted, the
# IDELAYE2 taps were never calibrated, the frame lane never aligned, and adc_a/adc_b sat
# at exactly 0 while the lock-in integrated zeros. RedPitaya use fclk[3] for this exact
# purpose (red_pitaya_top_ll.sv:300).
#   FCLK_CLK0 125 MHz : fabric + AXI (VERIFIED on hardware — do not change)
#   FCLK_CLK3 200 MHz : IDELAYCTRL reference for the ADC front-end's ISERDES
#                       input delays. Taken from the PS rather than an ADC-derived
#                       MMCM so it is present and stable regardless of ADC state —
#                       IDELAYCTRL never calibrates without a live 200 MHz REFCLK.
# ============================================================================
set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7 ps_0]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "0" Master "Disable" Slave "Disable"} \
    [get_bd_cells ps_0]
set_property -dict [list \
    CONFIG.PCW_USE_M_AXI_GP0 {1} \
    CONFIG.PCW_EN_CLK0_PORT {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {125} \
    CONFIG.PCW_EN_CLK3_PORT {1} \
    CONFIG.PCW_FPGA3_PERIPHERAL_FREQMHZ {200} \
] $ps
# Fabric/AXI clock = PS FCLK_CLK0 (125 MHz, independent of the ADC).
set CLK_PIN    [get_bd_pins ps_0/FCLK_CLK0]
set REFCLK_PIN [get_bd_pins ps_0/FCLK_CLK3]   ;# 200 MHz IDELAYCTRL ref (MEASURED)
connect_bd_net [get_bd_pins ps_0/FCLK_CLK0] [get_bd_pins ps_0/M_AXI_GP0_ACLK]

# ============================================================================
# AXI Interconnect: 1 slave (PS), 2 masters (register bank, streaming BRAM ctrl)
# ============================================================================
set ic [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect axi_ic]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {2}] $ic

# ============================================================================
# Processor System Reset (ADC clock as slowest_sync_clk)
# ============================================================================
set rst [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset rst_sys]
connect_bd_net $CLK_PIN                         [get_bd_pins rst_sys/slowest_sync_clk]
connect_bd_net [get_bd_pins ps_0/FCLK_RESET0_N] [get_bd_pins rst_sys/ext_reset_in]
set RST_PIN [get_bd_pins rst_sys/peripheral_aresetn]

# ============================================================================
# Board A structural top (single module cell)
# ============================================================================
set top [create_bd_cell -type module -reference board_a_top board_a_top_0]

# ============================================================================
# Streaming BRAM (True Dual Port) + AXI BRAM controller (host RB reads on A)
#   1024 records x 7 words x 4 bytes = 28672 bytes -> depth 8192 words (32K)
# ============================================================================
set sbuf_bram [create_bd_cell -type ip -vlnv xilinx.com:ip:blk_mem_gen blk_mem_sb]
set_property -dict [list \
    CONFIG.Memory_Type {True_Dual_Port_RAM} \
    CONFIG.Use_Byte_Write_Enable {true} \
    CONFIG.Byte_Size {8} \
    CONFIG.Write_Width_A {32} \
    CONFIG.Write_Depth_A {8192} \
    CONFIG.Read_Width_A {32} \
    CONFIG.Write_Width_B {32} \
    CONFIG.Read_Width_B {32} \
    CONFIG.Operating_Mode_A {WRITE_FIRST} \
    CONFIG.Operating_Mode_B {WRITE_FIRST} \
    CONFIG.Enable_A {Always_Enabled} \
    CONFIG.Enable_B {Always_Enabled} \
    CONFIG.Use_RSTA_Pin {false} \
    CONFIG.Use_RSTB_Pin {false} \
    CONFIG.Register_PortA_Output_of_Memory_Primitives {false} \
    CONFIG.Register_PortB_Output_of_Memory_Primitives {false} \
] $sbuf_bram

set sbuf_ctrl [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_bram_ctrl bram_ctrl_sb]
set_property -dict [list \
    CONFIG.SINGLE_PORT_BRAM {1} \
    CONFIG.DATA_WIDTH {32} \
    CONFIG.PROTOCOL {AXI4LITE} \
] $sbuf_ctrl

# ============================================================================
# Clock + reset fan-out
# ============================================================================
foreach clk_target {
    axi_ic/ACLK  axi_ic/S00_ACLK  axi_ic/M00_ACLK  axi_ic/M01_ACLK
    board_a_top_0/clk
    board_a_top_0/S_AXI_ACLK
    bram_ctrl_sb/s_axi_aclk
    blk_mem_sb/clka
    blk_mem_sb/clkb
} {
    connect_bd_net $CLK_PIN [get_bd_pins $clk_target]
}

foreach rst_target {
    board_a_top_0/rst_n
    board_a_top_0/S_AXI_ARESETN
    bram_ctrl_sb/s_axi_aresetn
} {
    connect_bd_net $RST_PIN [get_bd_pins $rst_target]
}
connect_bd_net [get_bd_pins rst_sys/interconnect_aresetn] [get_bd_pins axi_ic/ARESETN]
connect_bd_net $RST_PIN [get_bd_pins axi_ic/S00_ARESETN]
connect_bd_net $RST_PIN [get_bd_pins axi_ic/M00_ARESETN]
connect_bd_net $RST_PIN [get_bd_pins axi_ic/M01_ARESETN]

# ============================================================================
# AXI: PS -> Interconnect -> {board_a_top/S_AXI, streaming BRAM ctrl}
# (board_a_top's S_AXI_* pins are inferred as an AXI4-Lite interface.)
# ============================================================================
connect_bd_intf_net [get_bd_intf_pins ps_0/M_AXI_GP0] [get_bd_intf_pins axi_ic/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins axi_ic/M00_AXI] [get_bd_intf_pins board_a_top_0/S_AXI]
connect_bd_intf_net [get_bd_intf_pins axi_ic/M01_AXI] [get_bd_intf_pins bram_ctrl_sb/S_AXI]
connect_bd_intf_net [get_bd_intf_pins bram_ctrl_sb/BRAM_PORTA] [get_bd_intf_pins blk_mem_sb/BRAM_PORTA]

# ============================================================================
# Streaming buffer (in board_a_top) -> BRAM port B (write-only from PL)
# ============================================================================
connect_bd_net [get_bd_pins board_a_top_0/stream_bram_we]   [get_bd_pins blk_mem_sb/web]
connect_bd_net [get_bd_pins board_a_top_0/stream_bram_addr] [get_bd_pins blk_mem_sb/addrb]
connect_bd_net [get_bd_pins board_a_top_0/stream_bram_data] [get_bd_pins blk_mem_sb/dinb]

# ============================================================================
# ADC front-end -> board_a_top : RAW PINS ONLY.
#
# Every buffer for these pins (IBUFDS on the 5 serial lanes + the returned DCO,
# OBUFDS on ADDCLKIN, IBUF on dac_clk_i) is instantiated inside adc_frontend_ll,
# together with the PLL, IDELAYCTRL and the ISERDES bank. Do NOT insert util_ds_buf
# or xlconcat cells here — double-buffering an LVDS pin is a synthesis error, and
# the lane concatenation order inside the wrapper is load-bearing (it fixes which
# lane is the frame lane and which lane SER_INV=5'h8 inverts).
#
# The only BD-side clock the front-end needs is the 200 MHz IDELAYCTRL reference.
# ============================================================================
connect_bd_net $REFCLK_PIN [get_bd_pins board_a_top_0/idelay_refclk]

# U18 board oscillator, 125 MHz single-ended. INPUT. This is the PLL source that
# generates ADDCLKIN — without it the AD366x never serializes.
create_bd_port -dir I dac_clk_i
connect_bd_net [get_bd_ports dac_clk_i] [get_bd_pins board_a_top_0/dac_clk_i]

# Board clock-generator control (V17/U17/V15). pll_hi/pll_lo configure the generator that
# drives U18 (dac_clk_i) -- the reference for the whole ADC front-end PLL. Without them U18
# is dead, the PLL never locks, adc_en never asserts, and every ADC sample reads exactly 0
# (observed on hardware: adc_debug_status = 0x02, idelay_ready=1 but pll_locked=0).
# NOTE: foreach is fine HERE -- this is a real Tcl script. It is only .xdc that forbids it.
foreach cgport {clk_sel_o pll_hi_o pll_lo_o} {
    create_bd_port -dir O $cgport
    connect_bd_net [get_bd_ports $cgport] [get_bd_pins board_a_top_0/$cgport]
}

# ADC differential inputs: returned DCO (bit clock), frame clock, 4 data lanes.
foreach p {
    adc_dclk_i_p adc_dclk_i_n
    adc_fclk_i_p adc_fclk_i_n
    adc_data_i_0_p adc_data_i_0_n adc_data_i_1_p adc_data_i_1_n
    adc_datb_i_0_p adc_datb_i_0_n adc_datb_i_1_p adc_datb_i_1_n
} {
    create_bd_port -dir I $p
    connect_bd_net [get_bd_ports $p] [get_bd_pins board_a_top_0/$p]
}

# ADDCLKIN out to the ADC (differential, driven by the wrapper's OBUFDS)
# + ADC SPI/control pins held at their safe, non-disturbing values.
create_bd_port -dir O adc_dclk_o_p
create_bd_port -dir O adc_dclk_o_n
create_bd_port -dir O adc_sen_o
create_bd_port -dir O adc_sclk_o
create_bd_port -dir IO adc_sdio_io
create_bd_port -dir O adc_rst_o
create_bd_port -dir O adc_pdn_o
connect_bd_net [get_bd_pins board_a_top_0/adc_dclk_o_p] [get_bd_ports adc_dclk_o_p]
connect_bd_net [get_bd_pins board_a_top_0/adc_dclk_o_n] [get_bd_ports adc_dclk_o_n]
connect_bd_net [get_bd_pins board_a_top_0/adc_sen_o]   [get_bd_ports adc_sen_o]
connect_bd_net [get_bd_pins board_a_top_0/adc_sclk_o]  [get_bd_ports adc_sclk_o]
connect_bd_net [get_bd_pins board_a_top_0/adc_sdio_io] [get_bd_ports adc_sdio_io]
connect_bd_net [get_bd_pins board_a_top_0/adc_rst_o]   [get_bd_ports adc_rst_o]
connect_bd_net [get_bd_pins board_a_top_0/adc_pdn_o]   [get_bd_ports adc_pdn_o]

# NOTE: bit alignment is NOT a bring-up gate any more — adc366x_top self-aligns
# in fabric (it barrel-shifts until the frame lane reads 8'hFF/8'h00, with the
# ISERDES BITSLIP pin tied 0). IDELAY taps are loaded once from the wrapper's
# SER_DDLY default (tap 2 on all 5 lanes, the vendor's hardware value).

# ============================================================================
# DAC dual parallel bus -> external ports
# (No dac_clk_o: U18 is the dac_clk_i INPUT above, not a forwarded output.)
# ============================================================================
create_bd_port -dir O -from 13 -to 0 dac_data_o
create_bd_port -dir O -from 13 -to 0 dac_datb_o
create_bd_port -dir O dac_wrta_o
create_bd_port -dir O dac_wrtb_o
connect_bd_net [get_bd_pins board_a_top_0/dac_data_o] [get_bd_ports dac_data_o]
connect_bd_net [get_bd_pins board_a_top_0/dac_datb_o] [get_bd_ports dac_datb_o]
connect_bd_net [get_bd_pins board_a_top_0/dac_wrta_o] [get_bd_ports dac_wrta_o]
connect_bd_net [get_bd_pins board_a_top_0/dac_wrtb_o] [get_bd_ports dac_wrtb_o]

# DAISY / S1-S2 slave sync pair
create_bd_port -dir O daisy_p_o
create_bd_port -dir O daisy_n_o
create_bd_port -dir I daisy_p_i
create_bd_port -dir I daisy_n_i
connect_bd_net [get_bd_pins board_a_top_0/daisy_p_o] [get_bd_ports daisy_p_o]
connect_bd_net [get_bd_pins board_a_top_0/daisy_n_o] [get_bd_ports daisy_n_o]
connect_bd_net [get_bd_ports daisy_p_i]              [get_bd_pins board_a_top_0/daisy_p_i]
connect_bd_net [get_bd_ports daisy_n_i]              [get_bd_pins board_a_top_0/daisy_n_i]

# LEDs
create_bd_port -dir O -from 7 -to 0 led_o
connect_bd_net [get_bd_pins board_a_top_0/led_o] [get_bd_ports led_o]

# ============================================================================
# Address mapping
# ============================================================================
assign_bd_address -target_address_space /ps_0/Data \
    [get_bd_addr_segs board_a_top_0/S_AXI/reg0] -force
set_property offset 0x40000000 [get_bd_addr_segs ps_0/Data/SEG_board_a_top_0_reg0]
set_property range  4K         [get_bd_addr_segs ps_0/Data/SEG_board_a_top_0_reg0]

assign_bd_address -target_address_space /ps_0/Data \
    [get_bd_addr_segs bram_ctrl_sb/S_AXI/Mem0] -force
set_property offset 0x40010000 [get_bd_addr_segs ps_0/Data/SEG_bram_ctrl_sb_Mem0]
set_property range  32K        [get_bd_addr_segs ps_0/Data/SEG_bram_ctrl_sb_Mem0]

# ============================================================================
# Validate, save, wrap, set synthesis top
# ============================================================================
validate_bd_design
save_bd_design

set bd_file       [get_files ${bd_name}.bd]
set wrapper_files [make_wrapper -files $bd_file -top -force]
add_files -norecurse $wrapper_files
set_property top ${bd_name}_wrapper [current_fileset]
update_compile_order -fileset sources_1

puts "\n=== Block design '$bd_name' created ==="
puts "  Register bank:   0x40000000 (4K)"
puts "  Streaming BRAM:  0x40010000 (32K)"
puts "  Fabric clock:    ps_0/FCLK_CLK0 (125 MHz)"
puts "  IDELAY refclk:   ps_0/FCLK_CLK3 (200 MHz, measured on hardware)"
puts "  ADC front-end:   adc_frontend_ll (RTL; raw diff pins, no BD buffers)"
