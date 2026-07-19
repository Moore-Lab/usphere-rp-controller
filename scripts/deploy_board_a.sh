#!/usr/bin/env bash
# Host-side: convert the Vivado .bit, ship it to the board, reconfigure the ADC, load the bitstream.
#   usage: scripts/deploy_board_a.sh <board_a.bit> [root@ip]
set -euo pipefail
BIT=${1:?usage: deploy_board_a.sh <board_a.bit> [root@ip]}
RP=${2:-root@192.168.8.137}
TMP=$(mktemp -d)
python3 "$(dirname "$0")/bit2bin.py" "$BIT" "$TMP/board_a.bin"
scp -q "$TMP/board_a.bin" "$(dirname "$0")/adc_reconfig.sh" "$RP:/tmp/"
ssh "$RP" 'sh /tmp/adc_reconfig.sh /tmp/board_a.bin'
rm -rf "$TMP"
