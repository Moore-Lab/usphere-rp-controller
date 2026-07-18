#!/usr/bin/env bash
#
# elaborate.sh — smoke-elaborate Board A (SLAVE) with Icarus Verilog.
#
# This is the RUNNABLE ACCEPTANCE for WP-BD-A: it compiles the structural top
# board_a_top.v, the GENERATED register bank board_a_regs.v, and every reused
# framework RTL module the top instantiates, into build/board_a_top.vvp. A clean
# elaboration (exit 0) proves the composition wires up with no port/width
# mismatches — the thing per-module testbenches cannot catch. The full Vivado
# bitstream (create_project.tcl -> build.tcl, WNS>=0) is a separate GATE run on
# the device machine.
#
# Compiled with -DSIM so sync_io swaps its IBUFDS/OBUFDS for plain wires; the
# ODDR in dac_interface is supplied by fpga/board_a/sim_primitives.v. The sine
# LUT (.mem) is copied next to the build so a follow-on `vvp` run is clean.
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="${HERE}/build"
RTL="C:/Users/yalem/OneDrive/Desktop/usphere-feedback-controller/red-pitiya-feedback-controller/rtl"

rm -rf "${BUILD}"
mkdir -p "${BUILD}/src"

# Memory init files consumed by $readmemh at (optional) run time.
#   lock_in.v : "sine_lut.mem"        (cwd)
#   dac_sine.v: "src/sine_lut.mem"    (under -DSIM)
cp "${RTL}/dsp/sine_lut.mem"   "${BUILD}/sine_lut.mem"
cp "${RTL}/dsp/sine_lut.mem"   "${BUILD}/src/sine_lut.mem"
cp "${RTL}/dsp/fir_coeffs.mem" "${BUILD}/fir_coeffs.mem" 2>/dev/null || true

# Instantiated framework RTL (read the real ports — do NOT guess).
SRCS=(
    "${HERE}/board_a_top.v"
    "${HERE}/board_a_regs.v"
    "${HERE}/sim_primitives.v"
    "${RTL}/io/adc_interface.v"
    "${RTL}/io/sign_extend_14to16.v"
    "${RTL}/io/dac_interface.v"
    "${RTL}/measurement/lock_in.v"
    "${RTL}/feedback/pid_controller.v"
    "${RTL}/dsp/nco_summer.v"
    "${RTL}/dsp/dac_sine.v"
    "${RTL}/infra/streaming_buffer.v"
    "${RTL}/infra/sync_io.v"
    "${RTL}/feedback/decouple.v"
)

echo "=== iverilog smoke-elaboration: board_a_top ==="
( cd "${BUILD}" && iverilog -g2012 -DSIM -s board_a_top \
    -o "${BUILD}/board_a_top.vvp" "${SRCS[@]}" )

echo "PASS: board_a_top elaborated cleanly -> ${BUILD}/board_a_top.vvp"
