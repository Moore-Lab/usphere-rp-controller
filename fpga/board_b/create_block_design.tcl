# create_block_design.tcl — Board B (MASTER) block design.
#
# Wraps the structural top board_b_top as a single module cell and adds the
# platform IP the reusable RTL cannot contain: the Zynq PS, the AXI
# interconnect, the ADC-clock IBUFDS/BUFG, the processor reset, and the
# streaming BRAM (blk_mem_gen) with its AXI BRAM controller for host RB reads.
#
# AXI address map (from PS view) — same scheme as Board A:
#   0x40000000  board_b_top/s_axi   (register bank, 4K)
#   0x40010000  streaming BRAM      (32K)
#
# Streaming BRAM sizing (INTERFACES §3, WORDS_PER_RECORD=6):
#   1024 records x 6 words x 4 bytes = 24576 bytes -> next power-of-2 = 8192
#   words (32K). Board A packs 7-word / 28-byte records (28672 -> 8192 words);
#   Board B's 6-word / 24-byte records scale the used span to 24576 bytes, which
#   rounds to the SAME 8192-word (32K) BRAM. board_b_top's sbuf_bram_addr is
#   15-bit byte-addressed (clog2(1024*6*4)=15), consistent with 8192 words.
#
# Clocking: adc_clk_p/n -> IBUFDS -> BUFG -> 125 MHz fabric clock, drives the
# whole PL and the AXI bus (FCLK_CLK0 enabled but unused for logic). board_b_top
# takes a SINGLE clk/rst_n for both the fabric datapath and its AXI4-Lite slave
# (no separate S_AXI_ACLK/ARESETN, unlike Board A).
#
# 65-16 TI I/O (WP-BD-B-IO): board_b_top now MERGES the serial-LVDS io — one
# adc_deserial_ll de-serialises both ADC channels and dac_interface_ll drives the
# two 14-bit DAC buses, all inside the top. So the ADC/DAC device pins wire
# STRAIGHT to board_b_top (this BD adds no ADC/DAC front-end IP). The only extra
# platform clock this needs is the 200 MHz IDELAYCTRL reference (refclk) for the
# ADC IDELAY calibration; it comes from a clocking wizard off the PS FCLK below.
# The SERDES regional clocking (BUFIO/BUFR) and IDELAY tap calibration are a
# Vivado-synthesis + on-hardware bring-up GATE (see adc_deserial_ll.v).
#
# Board B is the sync MASTER: master_pulse = z_gate_done is transported on the
# DAISY-OUT pair and echoed on out_sync_o (scope sync). MASTER vs SLAVE is a
# runtime register selection (sync_control), so nothing in the BD hard-selects it.

set bd_name "system"

if {[llength [get_bd_designs -quiet $bd_name]] > 0} {
    current_bd_design $bd_name
    delete_bd_design $bd_name
}
create_bd_design $bd_name
current_bd_design $bd_name

# ============================================================================
# Clocking: ADC clock -> IBUFDS -> BUFG -> fabric clock
# ============================================================================
create_bd_port -dir I adc_clk_p
create_bd_port -dir I adc_clk_n

set ibufds [create_bd_cell -type ip -vlnv xilinx.com:ip:util_ds_buf adc_clk_ibuf]
set_property CONFIG.C_BUF_TYPE {IBUFDS} $ibufds
connect_bd_net [get_bd_ports adc_clk_p] [get_bd_pins adc_clk_ibuf/IBUF_DS_P]
connect_bd_net [get_bd_ports adc_clk_n] [get_bd_pins adc_clk_ibuf/IBUF_DS_N]

set bufg [create_bd_cell -type ip -vlnv xilinx.com:ip:util_ds_buf adc_clk_bufg]
set_property CONFIG.C_BUF_TYPE {BUFG} $bufg
connect_bd_net [get_bd_pins adc_clk_ibuf/IBUF_OUT] [get_bd_pins adc_clk_bufg/BUFG_I]
set CLK_PIN [get_bd_pins adc_clk_bufg/BUFG_O]

# ============================================================================
# Zynq Processing System (7020)
# ============================================================================
set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7 ps_0]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "0" Master "Disable" Slave "Disable"} \
    [get_bd_cells ps_0]
set_property -dict [list \
    CONFIG.PCW_USE_M_AXI_GP0 {1} \
    CONFIG.PCW_EN_CLK0_PORT {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {125} \
] $ps
connect_bd_net $CLK_PIN [get_bd_pins ps_0/M_AXI_GP0_ACLK]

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
# Board B structural top (single module cell)
# ============================================================================
set top [create_bd_cell -type module -reference board_b_top board_b_top_0]

# ============================================================================
# Streaming BRAM (True Dual Port) + AXI BRAM controller (host RB reads on B)
#   1024 records x 6 words x 4 bytes = 24576 bytes -> depth 8192 words (32K)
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
#   board_b_top uses ONE clk/rst_n for both the fabric datapath and its
#   AXI4-Lite slave (no separate S_AXI_ACLK/S_AXI_ARESETN pins).
# ============================================================================
foreach clk_target {
    axi_ic/ACLK  axi_ic/S00_ACLK  axi_ic/M00_ACLK  axi_ic/M01_ACLK
    board_b_top_0/clk
    bram_ctrl_sb/s_axi_aclk
    blk_mem_sb/clka
    blk_mem_sb/clkb
} {
    connect_bd_net $CLK_PIN [get_bd_pins $clk_target]
}

foreach rst_target {
    board_b_top_0/rst_n
    bram_ctrl_sb/s_axi_aresetn
} {
    connect_bd_net $RST_PIN [get_bd_pins $rst_target]
}
connect_bd_net [get_bd_pins rst_sys/interconnect_aresetn] [get_bd_pins axi_ic/ARESETN]
connect_bd_net $RST_PIN [get_bd_pins axi_ic/S00_ARESETN]
connect_bd_net $RST_PIN [get_bd_pins axi_ic/M00_ARESETN]
connect_bd_net $RST_PIN [get_bd_pins axi_ic/M01_ARESETN]

# ============================================================================
# AXI: PS -> Interconnect -> {board_b_top/s_axi, streaming BRAM ctrl}
# (board_b_top's s_axi_* pins are inferred as an AXI4-Lite interface "s_axi".)
# ============================================================================
connect_bd_intf_net [get_bd_intf_pins ps_0/M_AXI_GP0] [get_bd_intf_pins axi_ic/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins axi_ic/M00_AXI] [get_bd_intf_pins board_b_top_0/s_axi]
connect_bd_intf_net [get_bd_intf_pins axi_ic/M01_AXI] [get_bd_intf_pins bram_ctrl_sb/S_AXI]
connect_bd_intf_net [get_bd_intf_pins bram_ctrl_sb/BRAM_PORTA] [get_bd_intf_pins blk_mem_sb/BRAM_PORTA]

# ============================================================================
# Streaming buffer (in board_b_top) -> BRAM port B (write-only from PL)
# ============================================================================
connect_bd_net [get_bd_pins board_b_top_0/sbuf_bram_we]   [get_bd_pins blk_mem_sb/web]
connect_bd_net [get_bd_pins board_b_top_0/sbuf_bram_addr] [get_bd_pins blk_mem_sb/addrb]
connect_bd_net [get_bd_pins board_b_top_0/sbuf_bram_data] [get_bd_pins blk_mem_sb/dinb]

# ============================================================================
# 200 MHz IDELAYCTRL reference for the ADC deserializer (adc_deserial_ll)
#   Clocking wizard off the fabric/ADC clock -> refclk. The exact source clock
#   and MMCM/PLL constraints are a Vivado GATE (see board_b.xdc header).
# ============================================================================
set clkwiz [create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz clk_wiz_ref]
set_property -dict [list \
    CONFIG.PRIM_IN_FREQ {125.000} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {200.000} \
    CONFIG.USE_RESET {false} \
] $clkwiz
connect_bd_net $CLK_PIN [get_bd_pins clk_wiz_ref/clk_in1]
connect_bd_net [get_bd_pins clk_wiz_ref/clk_out1] [get_bd_pins board_b_top_0/refclk]

# ============================================================================
# External I/O ports -> board_b_top (65-16 TI serial-LVDS io, merged in top)
# ============================================================================
# The ADC serial-LVDS data/clock pins, the ADC encode clock, the ADC ctrl/SPI
# pins, and the dual 14-bit DAC pins are all core ports of board_b_top now
# (adc_deserial_ll + dac_interface_ll live inside the top). Export them straight
# to matching external ports so board_b.xdc constrains them by name.
#   ch A = z CoM photodiode / AOM-piezo, ch B = spin photodiode / EOM.
foreach io_pin {
    adc_data_i  adc_datb_i  adc_dclk_i  adc_fclk_i  adc_dclk_o
    adc_rst_o   adc_pdn_o   adc_sen_o   adc_sclk_o  adc_sdio_io
    dac_data_o  dac_datb_o  dac_wrta_o  dac_wrtb_o  dac_clk_i
} {
    make_bd_pins_external -name $io_pin [get_bd_pins board_b_top_0/$io_pin]
}

# DAISY / S1-S2 master sync pair (Board B drives the master gate boundary out)
create_bd_port -dir O daisy_p_o
create_bd_port -dir O daisy_n_o
create_bd_port -dir I daisy_p_i
create_bd_port -dir I daisy_n_i
connect_bd_net [get_bd_pins board_b_top_0/daisy_p_o] [get_bd_ports daisy_p_o]
connect_bd_net [get_bd_pins board_b_top_0/daisy_n_o] [get_bd_ports daisy_n_o]
connect_bd_net [get_bd_ports daisy_p_i]              [get_bd_pins board_b_top_0/daisy_p_i]
connect_bd_net [get_bd_ports daisy_n_i]              [get_bd_pins board_b_top_0/daisy_n_i]

# Master gate strobe (scope sync) + 62.5 MS/s ADC valid strobe (debug probe)
create_bd_port -dir O out_sync_o
create_bd_port -dir O adc_valid_o
connect_bd_net [get_bd_pins board_b_top_0/out_sync_o]   [get_bd_ports out_sync_o]
connect_bd_net [get_bd_pins board_b_top_0/adc_valid_o]  [get_bd_ports adc_valid_o]

# ============================================================================
# Address mapping
# ============================================================================
assign_bd_address -target_address_space /ps_0/Data \
    [get_bd_addr_segs board_b_top_0/s_axi/reg0] -force
set_property offset 0x40000000 [get_bd_addr_segs ps_0/Data/SEG_board_b_top_0_reg0]
set_property range  4K         [get_bd_addr_segs ps_0/Data/SEG_board_b_top_0_reg0]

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
puts "  Fabric clock:    ADC clock (125 MHz)"
