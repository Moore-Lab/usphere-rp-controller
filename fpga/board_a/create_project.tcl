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

# --- Board A sources (structural top + generated register bank) ---
add_files [list \
    [file join $script_dir "board_a_top.v"] \
    [file join $script_dir "board_a_regs.v"] \
]

# --- Reused framework RTL (exactly the modules board_a_top instantiates) ---
# 65-16 (_ll) io: adc_deserial_ll (serial-LVDS ADC + ISERDES) + dac_interface_ll
# (dual parallel DAC). Their Xilinx primitives (ISERDESE2/IDELAYE2/IDELAYCTRL,
# ODDR) bind to the real Vivado UNISIM library — sim_primitives*.v are sim-only.
add_files [list \
    [file join $rtl_dir "io"          "adc_deserial_ll.v"] \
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

# --- Sine LUT (loaded by lock_in and dac_sine via $readmemh) ---
set sine_lut [file join $rtl_dir "dsp" "sine_lut.mem"]
add_files $sine_lut
set_property file_type {Memory Initialization Files} [get_files [file tail $sine_lut]]

# --- Constraints ---
add_files -fileset constrs_1 [file join $script_dir "board_a.xdc"]

# NOTE: sim_primitives.v (ODDR) and rtl/io/sim_primitives_ll.v (ISERDESE2 /
# IDELAYE2 / IDELAYCTRL) are iverilog-only stubs and are deliberately NOT added —
# Vivado binds the real UNISIM primitives.

# Build the block design (sets system_wrapper as the synthesis top).
source [file join $script_dir "create_block_design.tcl"]

puts "\n=== Project ready ==="
puts "  Synthesis/impl/bitstream: vivado -mode batch -source fpga/board_a/build.tcl"
puts "  Gate on WNS >= 0."
