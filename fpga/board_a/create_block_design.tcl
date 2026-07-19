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
# Clocking (65-16 TI, WP-BD-A-IO): the ADC bit clock adc_dclk (Y6/Y7) -> IBUFDS ->
# MMCM (clk_wiz) produces the 125 MHz fabric clock (drives the whole PL + AXI), the
# 200 MHz IDELAYCTRL reference (adc_refclk), and the deserializer bit clock. The ADC
# frame clock adc_fclk (Y8/Y9) -> IBUFDS -> board_a_top.adc_fclk_i. Each ADC data
# lane (adc_data_i[1:0], adc_datb_i[1:0]) -> IBUFDS -> board_a_top single-ended lane.
#
# 65-16 TI I/O front-end: the io blocks are the merged 65-16 (_ll) models —
# adc_deserial_ll (serial-LVDS 16-bit ADC + ISERDES) and dac_interface_ll (dual
# 14-bit parallel DAC). The exact MMCM parameters (VCO, phase), the ISERDES
# bit-alignment (BITSLIP/IDELAY taps), and the adc_dclk->fabric CDC constraint are
# Vivado-synthesis + on-hardware bring-up GATES; the cells/ports below are the
# prepared skeleton that the device build tunes.

set bd_name "system"

if {[llength [get_bd_designs -quiet $bd_name]] > 0} {
    current_bd_design $bd_name
    delete_bd_design $bd_name
}
create_bd_design $bd_name
current_bd_design $bd_name

# ============================================================================
# Clocking: ADC bit clock (adc_dclk) -> IBUFDS -> MMCM (clk_wiz)
#   clk_out1 = 125 MHz fabric clock (CLK_PIN, drives PL + AXI)
#   clk_out2 = 200 MHz IDELAYCTRL reference (adc_refclk -> board_a_top)
# The IBUFDS output (buffered bit clock) also feeds board_a_top.adc_dclk_i so the
# deserializer captures on the same bit clock. MMCM VCO/phase = Vivado gate.
# ============================================================================
# adc_dclk 125 MHz differential clock as an interface port carrying FREQ_HZ
# (RedPitaya sdc_ll: create_clock -period 8.0). Wrapper ports: adc_dclk_clk_p/_n.
set dclk_port [create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 adc_dclk]
set_property CONFIG.FREQ_HZ 125000000 [get_bd_intf_ports adc_dclk]
set dclk_ibuf [create_bd_cell -type ip -vlnv xilinx.com:ip:util_ds_buf adc_dclk_ibuf]
set_property CONFIG.C_BUF_TYPE {IBUFDS} $dclk_ibuf
connect_bd_intf_net $dclk_port [get_bd_intf_pins adc_dclk_ibuf/CLK_IN_D]
set DCLK_PIN [get_bd_pins adc_dclk_ibuf/IBUF_OUT]

set mmcm [create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz adc_mmcm]
set_property -dict [list \
    CONFIG.PRIM_IN_FREQ {125.000} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {125.000} \
    CONFIG.CLKOUT2_USED {true} \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {200.000} \
    CONFIG.USE_LOCKED {false} \
    CONFIG.USE_RESET {false} \
] $mmcm
connect_bd_net $DCLK_PIN [get_bd_pins adc_mmcm/clk_in1]
# The fabric/AXI clock is the PS FCLK_CLK0 (a known, always-present 125 MHz) — NOT the
# ADC DCO (adc_dclk), whose real frequency is uncharacterized and which is absent until the
# ADC is configured. Running the fabric on adc_dclk clocked the whole PL wrong (garbage
# register reads on hardware). CLK_PIN is set after the PS is created (below). The MMCM
# supplies only the 200 MHz IDELAYCTRL reference (off adc_dclk) for the ISERDES capture.
set REFCLK_PIN  [get_bd_pins adc_mmcm/clk_out2]   ;# 200 MHz IDELAYCTRL ref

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
# Fabric/AXI clock = PS FCLK_CLK0 (125 MHz, independent of the ADC).
set CLK_PIN [get_bd_pins ps_0/FCLK_CLK0]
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
# ADC serial-LVDS front-end -> board_a_top
#   The buffered bit clock (DCLK_PIN) and MMCM 200 MHz ref (REFCLK_PIN) feed the
#   deserializer directly. adc_fclk (Y8/Y9) and the 4 data lanes each go through
#   an IBUFDS to a single-ended board_a_top input. adc_dclk_o is forwarded out.
# ============================================================================
connect_bd_net $DCLK_PIN    [get_bd_pins board_a_top_0/adc_dclk_i]
connect_bd_net $REFCLK_PIN  [get_bd_pins board_a_top_0/adc_refclk]

# ADC frame clock (adc_fclk) diff input -> IBUFDS -> board_a_top.adc_fclk_i
create_bd_port -dir I adc_fclk_p
create_bd_port -dir I adc_fclk_n
set fclk_ibuf [create_bd_cell -type ip -vlnv xilinx.com:ip:util_ds_buf adc_fclk_ibuf]
set_property CONFIG.C_BUF_TYPE {IBUFDS} $fclk_ibuf
connect_bd_net [get_bd_ports adc_fclk_p] [get_bd_pins adc_fclk_ibuf/IBUF_DS_P]
connect_bd_net [get_bd_ports adc_fclk_n] [get_bd_pins adc_fclk_ibuf/IBUF_DS_N]
connect_bd_net [get_bd_pins adc_fclk_ibuf/IBUF_OUT] [get_bd_pins board_a_top_0/adc_fclk_i]

# ADC data lanes: ch A adc_data_i[1:0], ch B adc_datb_i[1:0]. Each diff lane ->
# a 1-bit IBUFDS; the two lanes of a channel are concatenated (xlconcat) so lane l
# drives bit l of the 2-bit board_a_top bus.
foreach {bus width} {adc_data_i 2 adc_datb_i 2} {
    set cat [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat ${bus}_cat]
    set_property CONFIG.NUM_PORTS $width $cat
    for {set l 0} {$l < $width} {incr l} {
        create_bd_port -dir I ${bus}_${l}_p
        create_bd_port -dir I ${bus}_${l}_n
        set ib [create_bd_cell -type ip -vlnv xilinx.com:ip:util_ds_buf ${bus}_${l}_ibuf]
        set_property CONFIG.C_BUF_TYPE {IBUFDS} $ib
        connect_bd_net [get_bd_ports ${bus}_${l}_p] [get_bd_pins ${bus}_${l}_ibuf/IBUF_DS_P]
        connect_bd_net [get_bd_ports ${bus}_${l}_n] [get_bd_pins ${bus}_${l}_ibuf/IBUF_DS_N]
        connect_bd_net [get_bd_pins ${bus}_${l}_ibuf/IBUF_OUT] [get_bd_pins ${bus}_cat/In${l}]
    }
    connect_bd_net [get_bd_pins ${bus}_cat/dout] [get_bd_pins board_a_top_0/${bus}]
}

# Bit clock forwarded to the ADC (ADDCLKIN, differential) + ADC SPI/control idle outputs.
create_bd_port -dir O adc_dclk_o_p
create_bd_port -dir O adc_dclk_o_n
create_bd_port -dir O adc_sen_o
create_bd_port -dir O adc_sclk_o
create_bd_port -dir IO adc_sdio_io
create_bd_port -dir O adc_rst_o
create_bd_port -dir O adc_pdn_o
set dclko_obuf [create_bd_cell -type ip -vlnv xilinx.com:ip:util_ds_buf adc_dclk_o_obuf]
set_property CONFIG.C_BUF_TYPE {OBUFDS} $dclko_obuf
connect_bd_net [get_bd_pins board_a_top_0/adc_dclk_o] [get_bd_pins adc_dclk_o_obuf/OBUF_IN]
connect_bd_net [get_bd_pins adc_dclk_o_obuf/OBUF_DS_P] [get_bd_ports adc_dclk_o_p]
connect_bd_net [get_bd_pins adc_dclk_o_obuf/OBUF_DS_N] [get_bd_ports adc_dclk_o_n]
connect_bd_net [get_bd_pins board_a_top_0/adc_sen_o]   [get_bd_ports adc_sen_o]
connect_bd_net [get_bd_pins board_a_top_0/adc_sclk_o]  [get_bd_ports adc_sclk_o]
connect_bd_net [get_bd_pins board_a_top_0/adc_sdio_io] [get_bd_ports adc_sdio_io]
connect_bd_net [get_bd_pins board_a_top_0/adc_rst_o]   [get_bd_ports adc_rst_o]
connect_bd_net [get_bd_pins board_a_top_0/adc_pdn_o]   [get_bd_ports adc_pdn_o]

# NOTE: the two per-channel data lanes are combined via xlconcat above (lane l ->
# bit l of the 2-bit board_a_top bus). Remaining ISERDES items (BITSLIP alignment,
# IDELAY tap tuning, the 250 MHz deserializer bit clock from adc_dclk) stay
# Vivado-synthesis + on-hardware bring-up GATES. See board_a.xdc.

# ============================================================================
# DAC dual parallel bus -> external ports
# ============================================================================
create_bd_port -dir O -from 13 -to 0 dac_data_o
create_bd_port -dir O -from 13 -to 0 dac_datb_o
create_bd_port -dir O dac_wrta_o
create_bd_port -dir O dac_wrtb_o
create_bd_port -dir O dac_clk_o
connect_bd_net [get_bd_pins board_a_top_0/dac_data_o] [get_bd_ports dac_data_o]
connect_bd_net [get_bd_pins board_a_top_0/dac_datb_o] [get_bd_ports dac_datb_o]
connect_bd_net [get_bd_pins board_a_top_0/dac_wrta_o] [get_bd_ports dac_wrta_o]
connect_bd_net [get_bd_pins board_a_top_0/dac_wrtb_o] [get_bd_ports dac_wrtb_o]
connect_bd_net [get_bd_pins board_a_top_0/dac_clk_o]  [get_bd_ports dac_clk_o]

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
