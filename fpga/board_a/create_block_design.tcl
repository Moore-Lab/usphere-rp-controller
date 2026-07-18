# create_block_design.tcl — Board A (SLAVE) block design.
#
# Wraps the structural top board_a_top as a single module cell and adds the
# platform IP the reusable RTL cannot contain: the Zynq PS, the AXI
# interconnect, the ADC-clock IBUFDS/BUFG, the processor reset, and the
# streaming BRAM (blk_mem_gen) with its AXI BRAM controller for host RB reads.
#
# AXI address map (from PS view):
#   0x40000000  board_a_top/S_AXI  (register bank, 4K)
#   0x40010000  streaming BRAM     (32K; 1024 records x 7 x 4 = 28672 bytes)
#
# Clocking: adc_clk_p/n -> IBUFDS -> BUFG -> 125 MHz fabric clock, drives the
# whole PL and the AXI bus (FCLK_CLK0 enabled but unused for logic).
#
# 65-16 TI I/O front-end caveat: adc_dat_a/adc_dat_b are the reused parallel ADC
# bus and dac_dat/dac_sel/dac_rst the reused interleaved DAC bus (125-14 models).
# The 65-16 serial-LVDS ADC deserializer + dual-DAC driver are a device gate (see
# board_a.xdc header); this BD composes the reusable top against the current io
# contract so the rest of the design (regs, lanes, streaming, sync) is buildable.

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
# External I/O ports -> board_a_top
# ============================================================================
# ADC parallel data (reused 125-14 model; see 65-16 gate caveat above)
create_bd_port -dir I -from 13 -to 0 adc_dat_a
create_bd_port -dir I -from 13 -to 0 adc_dat_b
connect_bd_net [get_bd_ports adc_dat_a] [get_bd_pins board_a_top_0/adc_dat_a]
connect_bd_net [get_bd_ports adc_dat_b] [get_bd_pins board_a_top_0/adc_dat_b]

# DAC interleaved bus
create_bd_port -dir O -from 13 -to 0 dac_dat
create_bd_port -dir O dac_wrt
create_bd_port -dir O dac_sel
create_bd_port -dir O dac_clk_o
create_bd_port -dir O dac_rst
connect_bd_net [get_bd_pins board_a_top_0/dac_dat]   [get_bd_ports dac_dat]
connect_bd_net [get_bd_pins board_a_top_0/dac_wrt]   [get_bd_ports dac_wrt]
connect_bd_net [get_bd_pins board_a_top_0/dac_sel]   [get_bd_ports dac_sel]
connect_bd_net [get_bd_pins board_a_top_0/dac_clk_o] [get_bd_ports dac_clk_o]
connect_bd_net [get_bd_pins board_a_top_0/dac_rst]   [get_bd_ports dac_rst]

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
puts "  Fabric clock:    ADC clock (125 MHz)"
