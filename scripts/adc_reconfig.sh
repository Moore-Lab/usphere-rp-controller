#!/bin/sh
# Run ON the Red Pitaya 65-16 (STEMlab 65-16 TI, profiles -i = 29).
#
# Restores the AD3663 ADC's SPI configuration, which our bitstream cannot write itself.
#
# Why this is needed (docs/DECISIONS.md, "three root causes"):
#   The ADC's 2-wire/16-bit mode (reg 0x07 = 0x4B) is NOT the power-on default, and it is written
#   over an SPI master that lives in the FPGA fabric -- specifically in RedPitaya's *v0.94 overlay*
#   bitstream, not their main one. rp_power_on -C2 pokes it via /dev/mem at 0x40000000+0x50, which
#   is OUR register base; running it while our bitstream is loaded would scribble on our register
#   bank (0x50/0x60 are meas_*) and never reach the ADC.
#
# So: put RedPitaya's overlay back, configure the ADC, then hand the fabric back to us. The ADC
# retains its configuration across the reconfiguration as long as the design that follows does not
# assert ADC_RESET (T17, active HIGH) -- ours drives adc_rst_o = 0. This is exactly the handoff
# RedPitaya themselves rely on when their main bitstream replaces v0.94 at boot.
set -e
BIN=${1:-/tmp/board_a.bin}

echo "== 1/3  restore RedPitaya's v0.94 bitstream (brings back the ADC SPI master)"
# NOT mkoverlay.sh: once the boot-time device-tree overlay is applied, fpgautil -o fails with
# "Overlay already exists in the live tree". The overlay only supplies the device-tree nodes, which
# are already live, so load the same bitstream straight through the FPGA manager instead.
MODEL=$(/opt/redpitaya/bin/profiles -f)          # 65-16 TI reports z20_125_ll
RP094=/opt/redpitaya/fpga/$MODEL/v0.94/fpga.bit.bin
[ -f "$RP094" ] || { echo "missing $RP094"; exit 1; }
mkdir -p /lib/firmware
cp "$RP094" /lib/firmware/rp094.bin
echo 0 > /sys/class/fpga_manager/fpga0/flags
echo rp094.bin > /sys/class/fpga_manager/fpga0/firmware
sleep 1
echo "   fpga0 state: $(cat /sys/class/fpga_manager/fpga0/state)"

echo "== 2/3  configure the ADC (ADC3663-65.xml: reset, 2-wire/16-bit, FCLK DIV, bit mapper)"
/opt/redpitaya/bin/rp_power_on -C2

echo "== 3/3  load our bitstream: $BIN"
[ -f "$BIN" ] || { echo "missing $BIN"; exit 1; }
mkdir -p /lib/firmware
cp "$BIN" /lib/firmware/board_a.bin
echo 0 > /sys/class/fpga_manager/fpga0/flags
echo board_a.bin > /sys/class/fpga_manager/fpga0/firmware
sleep 1
echo "fpga0 state: $(cat /sys/class/fpga_manager/fpga0/state)"
