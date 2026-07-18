#!/usr/bin/env bash
# elaborate.sh — WP-BD-B smoke elaboration of Board B.
# ============================================================================
# Icarus-elaborates board_b_top.v + the generated board_b_regs.v against the
# red-pitiya-feedback-controller RTL library it instantiates. Exit 0 => the
# structural top elaborates (every instantiated module's ports resolve).
#
# This is the runnable acceptance gate for WP-BD-B. The Vivado bitstream build
# (synth/impl, WNS >= 0, device machine) is a SEPARATE gate and is NOT run here.
#
# Build defines:
#   -DSIM                    swap sync_io + board_b_top IBUFDS/OBUFDS for plain
#                            wires and bind the SERDES/ODDR behavioural models
#                            (Icarus has no model for the Xilinx I/O primitives)
#   -DADC_FS=62500000        65-16 TI ADC sample rate (62.5 MS/s)
#   -DFABRIC_CLK=125000000   fabric/DAC clock => STROBE_DIV = 2 (WP-ADCFS)
#
# 65-16 TI (Z20_ll) serial io (WP-BD-B-IO): the parallel adc_interface +
# sign_extend_14to16 and the interleaved DAC are replaced by adc_deserial_ll +
# dac_interface_ll. Their unsynthesizable Xilinx I/O primitives get behavioural
# models under -DSIM ONLY: rtl/io/sim_primitives_ll.v (ISERDESE2/IDELAYE2/
# IDELAYCTRL) + this board's sim_io_primitives_ll.v (ODDR). Neither sim file is
# added to the Vivado project (real unisim primitives bind there — a GATE).
# ============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${HERE}/../.." && pwd)"
FW="${REPO_ROOT}/red-pitiya-feedback-controller/rtl"

# The framework submodule is a sibling checkout of usphere-feedback-controller;
# fall back to the main working tree if it isn't vendored under this worktree.
if [ ! -d "${FW}" ]; then
    FW="C:/Users/yalem/OneDrive/Desktop/usphere-feedback-controller/red-pitiya-feedback-controller/rtl"
fi

OUT_DIR="${HERE}/build"
mkdir -p "${OUT_DIR}"
OUT="${OUT_DIR}/board_b.elab.out"

SRCS=(
    "${HERE}/board_b_top.v"
    "${HERE}/board_b_regs.v"
    "${HERE}/sim_io_primitives_ll.v"
    "${FW}/io/adc_deserial_ll.v"
    "${FW}/io/dac_interface_ll.v"
    "${FW}/io/sim_primitives_ll.v"
    "${FW}/measurement/lock_in.v"
    "${FW}/measurement/freq_counter.v"
    "${FW}/feedback/pid_controller.v"
    "${FW}/feedback/lock_acquisition.v"
    "${FW}/feedback/decouple.v"
    "${FW}/dsp/nco_summer.v"
    "${FW}/dsp/dac_sine.v"
    "${FW}/infra/streaming_buffer.v"
    "${FW}/infra/sync_io.v"
)

echo "=== WP-BD-B elaborate: iverilog board_b_top (+ framework RTL) ==="
iverilog -g2012 -Wall \
    -DSIM -DADC_FS=62500000 -DFABRIC_CLK=125000000 \
    -s board_b_top \
    -o "${OUT}" \
    "${SRCS[@]}"

echo "=== elaboration OK -> ${OUT} ==="
