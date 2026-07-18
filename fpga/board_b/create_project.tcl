# create_project.tcl — Vivado project for Board B (MASTER) of the usphere
# feedback controller.  STEMlab 65-16 TI, part xc7z020clg400-1.
#
# GATE (device machine only — do NOT run in a worker session):
#   cd {.../usphere-feedback-controller}
#   vivado -mode batch -source fpga/board_b/build.tcl
# or interactively:
#   source fpga/board_b/create_project.tcl
#
# The Vivado project is written to fpga/board_b/vivado/ (git-ignored). Source of
# truth is fpga/board_b/*.v + *.xdc and the reused framework RTL submodule.
#
# Board B = z CoM (lock_in) + spin (freq_counter) lanes, and it is the MASTER
# board: its CoM gate boundary is transported over the DAISY link to align
# Board A (sync_io MASTER mode, register-selected at runtime via sync_control).

set script_dir [file normalize [file dirname [info script]]]         ;# fpga/board_b
set repo_root  [file normalize [file join $script_dir ".." ".."]]    ;# repo root
set rtl_dir    [file join $repo_root "red-pitiya-feedback-controller" "rtl"]

set project_name "board_b"
set project_dir  [file join $script_dir "vivado" $project_name]

puts "\n=== Creating project: $project_name (xc7z020clg400-1) ==="
puts "    Location: $project_dir"
puts "    Framework RTL: $rtl_dir"

create_project $project_name $project_dir -part xc7z020clg400-1 -force
set_property simulator_language Verilog [current_project]

# --- Board B sources (structural top + generated register bank) ---
add_files [list \
    [file join $script_dir "board_b_top.v"] \
    [file join $script_dir "board_b_regs.v"] \
]

# --- Reused framework RTL (exactly the modules board_b_top instantiates —
#     matches fpga/board_b/elaborate.sh; note the spin lane adds freq_counter +
#     lock_acquisition, and there is NO dac_interface: Board B drives dac_dat_a/b
#     straight from dac_sine with the MSB-flip). ---
add_files [list \
    [file join $rtl_dir "io"          "adc_interface.v"] \
    [file join $rtl_dir "io"          "sign_extend_14to16.v"] \
    [file join $rtl_dir "measurement" "lock_in.v"] \
    [file join $rtl_dir "measurement" "freq_counter.v"] \
    [file join $rtl_dir "feedback"    "pid_controller.v"] \
    [file join $rtl_dir "feedback"    "lock_acquisition.v"] \
    [file join $rtl_dir "feedback"    "decouple.v"] \
    [file join $rtl_dir "dsp"         "nco_summer.v"] \
    [file join $rtl_dir "dsp"         "dac_sine.v"] \
    [file join $rtl_dir "infra"       "streaming_buffer.v"] \
    [file join $rtl_dir "infra"       "sync_io.v"] \
]
set_property file_type {Verilog} [get_files *.v]

# --- Sine LUT (loaded by lock_in and dac_sine via $readmemh) ---
set sine_lut [file join $rtl_dir "dsp" "sine_lut.mem"]
add_files $sine_lut
set_property file_type {Memory Initialization Files} [get_files [file tail $sine_lut]]

# --- Constraints ---
add_files -fileset constrs_1 [file join $script_dir "board_b.xdc"]

# NOTE: sim_primitives.v (iverilog ODDR/IBUFDS stub) is deliberately NOT added —
# Vivado uses the real UNISIM primitives.

# Build the block design (sets system_wrapper as the synthesis top).
source [file join $script_dir "create_block_design.tcl"]

puts "\n=== Project ready ==="
puts "  Synthesis/impl/bitstream: vivado -mode batch -source fpga/board_b/build.tcl"
puts "  Gate on WNS >= 0."
