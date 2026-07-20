# create_project.tcl — Vivado project for Board A (SLAVE) of the usphere
# feedback controller.  STEMlab 65-16 TI, part xc7z020clg400-1.
#
# GATE (device machine only — do NOT run in a worker session):
#   cd {.../usphere-feedback-controller}
#   vivado -mode batch -source fpga/board_a/build.tcl
# or interactively:
#   source fpga/board_a/create_project.tcl
#
# The Vivado project is written to fpga/board_a/vivado/ (git-ignored). Source of
# truth is fpga/board_a/*.v + *.xdc and the reused framework RTL submodule.

set script_dir [file normalize [file dirname [info script]]]         ;# fpga/board_a
set repo_root  [file normalize [file join $script_dir ".." ".."]]    ;# repo root
set rtl_dir    [file join $repo_root "red-pitiya-feedback-controller" "rtl"]

set project_name "board_a"
set project_dir  [file join $script_dir "vivado" $project_name]

puts "\n=== Creating project: $project_name (xc7z020clg400-1) ==="
puts "    Location: $project_dir"
puts "    Framework RTL: $rtl_dir"

create_project $project_name $project_dir -part xc7z020clg400-1 -force
set_property simulator_language Verilog [current_project]

# --- Board A sources (structural top + generated register bank + ADC front-end) ---
add_files [list \
    [file join $script_dir "board_a_top.v"] \
    [file join $script_dir "board_a_regs.v"] \
    [file join $script_dir "adc_frontend_ll.v"] \
]

# --- Vendored RedPitaya ADC front-end (WP-ADC-FE) ---
# (c) Red Pitaya, RedPitaya-FPGA Release-2025.2 — verbatim. SystemVerilog: the
# file_type is forced below since the project's simulator_language is Verilog.
set rp_adc_srcs [list \
    [file join $script_dir "rp_adc" "adc366x_top.sv"] \
    [file join $script_dir "rp_adc" "red_pitaya_pll_ll.sv"] \
    [file join $script_dir "rp_adc" "sync.v"] \
]
add_files $rp_adc_srcs

# --- Reused framework RTL (exactly the modules board_a_top instantiates) ---
# 65-16 (_ll) io: dac_interface_ll (dual parallel DAC). Its ODDR — and the ADC
# front-end's IBUFDS/OBUFDS/IBUFGDS/BUFIO/BUFR/IDELAYE2/ISERDESE2/IDELAYCTRL/
# PLLE2_ADV — bind to the real Vivado UNISIM library; the sim stub files are
# iverilog-only and are NOT added (see the note at the bottom of this file).
# adc_deserial_ll is GONE: it never clocked the ADC and read zero on hardware.
add_files [list \
    [file join $rtl_dir "io"          "dac_interface_ll.v"] \
    [file join $rtl_dir "measurement" "lock_in.v"] \
    [file join $rtl_dir "feedback"    "pid_controller.v"] \
    [file join $rtl_dir "dsp"         "nco_summer.v"] \
    [file join $rtl_dir "dsp"         "dac_sine.v"] \
    [file join $rtl_dir "infra"       "streaming_buffer.v"] \
    [file join $rtl_dir "infra"       "sync_io.v"] \
    [file join $rtl_dir "feedback"    "decouple.v"] \
]
set_property file_type {Verilog} [get_files *.v]
set_property file_type {SystemVerilog} [get_files *.sv]

# --- Sine LUT (loaded by lock_in and dac_sine via $readmemh) ---
set sine_lut [file join $rtl_dir "dsp" "sine_lut.mem"]
add_files $sine_lut
set_property file_type {Memory Initialization Files} [get_files [file tail $sine_lut]]

# --- Verilog defines ---
# Z20_LL exposes adc366x_top's par_clk_o port (the BUFG'd BUFR/4 62.5 MHz word
# clock). That define IS this board, and adc_frontend_ll needs the word clock as
# the source domain of the measurement CDC (see adc_frontend_ll.v section 7). The
# vendored source stays verbatim — this is a compile-time define only, mirrored by
# `iverilog -DZ20_LL` in elaborate.sh.
set_property verilog_define {Z20_LL} [get_filesets sources_1]

# --- Constraints ---
add_files -fileset constrs_1 [file join $script_dir "board_a.xdc"]

# Timing exceptions go in a SEPARATE, IMPLEMENTATION-ONLY file. Everything in it
# references a block-design PS7 clock (clk_fpga_0 / clk_fpga_3) or a cell inside the
# BD, none of which exist while synthesis reads the constraint set. When these lived
# in board_a.xdc, Vivado reported "No clocks matched" (12-627) plus CRITICAL WARNING
# 12-4739 and applied NOTHING -- so the asynchronous clock groups had never actually
# taken effect, in any Board A build, including ones whose WNS we treated as evidence.
set timing_xdc [file join $script_dir "board_a_timing.xdc"]
add_files -fileset constrs_1 $timing_xdc
set_property USED_IN_SYNTHESIS false [get_files $timing_xdc]
set_property PROCESSING_ORDER LATE   [get_files $timing_xdc]

# NOTE: sim_primitives.v (ODDR) and sim_xil_stubs.v (IBUF / IBUFDS / IBUFGDS /
# OBUFDS / BUFG / BUFIO / BUFR / IDELAYE2 / ISERDESE2 / IDELAYCTRL / PLLE2_ADV)
# are iverilog-only stubs and are deliberately NOT added — Vivado binds the real
# UNISIM primitives. Adding them would shadow the hard macros and silently
# produce a design that captures nothing.

# Build the block design (sets system_wrapper as the synthesis top).
source [file join $script_dir "create_block_design.tcl"]

# --- Implementation effort ---------------------------------------------------
# Enable physical optimisation (pre- and post-route). The critical path is inside the
# PID integrator: i_increment_s2_reg -> integrator_state_reg, 16 logic levels with 13
# CARRY4 (a 32-bit add plus the anti-windup saturation compares) in one 8 ns period.
# It came in at 7.9 ns and flips sign with placement luck: +0.292 ns on one build,
# -0.066 ns on the next with no RTL change.
#
# NOTE: this path is NOT a multicycle candidate, though it looks like one. The PID only
# updates on a new measurement (~10-20 kHz), so it is tempting to relax it -- but
# pid_controller.v launches i_increment_s2 on valid_s1 and captures integrator_state on
# valid_s2, which is the VERY NEXT cycle. The data genuinely has one clock period.
# A set_multicycle_path here would close timing by asserting something false and would
# corrupt the integrator on silicon. If phys_opt cannot hold this path, the correct fix
# is to pipeline the integrator adder in the framework (a gated change), not to weaken
# the constraint.
set_property STEPS.PHYS_OPT_DESIGN.IS_ENABLED            true [get_runs impl_1]
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]

puts "\n=== Project ready ==="
puts "  Synthesis/impl/bitstream: vivado -mode batch -source fpga/board_a/build.tcl"
puts "  Gate on WNS >= 0."
