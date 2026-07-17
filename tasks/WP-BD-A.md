# WP-BD-A — Board A block design (x, y — slave)

**Repo:** usphere-feedback-controller · **Branch:** `wp/WP-BD-A` · **Status:** docs/STATUS.md
**Owns (exclusive):** `fpga/board_a/**` (structural top, block-design Tcl, xdc, build scripts).
**Depends on (must be `done`):** WP-SPEC, WP-ADCFS, WP-FIFO, WP-SYNC, WP-DECOUPLE-STUB.

## Objective
Assemble Board A (the **slave**): the generated `board_a_regs` + **two `lock_in` lanes** (x, y) each
→ `pid_controller` → `nco_summer` → `dac_sine` → `dac_interface`; the `streaming_buffer`
(`words_per_record=7`); `sync_io` in **slave** mode; and the **reserved** inter-board lane +
`decouple` block **bypassed**. Emit a structural Verilog top (iverilog-elaborable) + a thin Vivado Tcl
that adds the Zynq PS7 + AXI interconnect + BRAM controllers around it (WP-6 pattern from the
framework; adapt the spin repo's known-good `create_block_design.tcl`).

## Interfaces consumed
INTERFACES §1 (board_a regs, ports `<reg>_o/_i`), §2 (`lock_in` measurement), §3 (record layout, 7
words), §7 (owned paths). ADC at 62.5 MS/s (WP-ADCFS). `sync_io` slave (WP-SYNC).

## Interfaces provided
A loadable Board A bitstream exposing the board_a register bank + streaming buffer at
`0x40000000`-based addresses for the host (WP-MIMO-HOST / WP-DAQ).

## Acceptance check (executable)
```
iverilog -o topA.out fpga/board_a/src/*.v <framework rtl paths> && vvp topA.out   # elaboration smoke
scripts/build_and_test.sh board_a        # Vivado batch build → WNS >= 0   [Vivado + board GATE]
```
Pass = structural top elaborates; the Vivado build meets timing (WNS ≥ 0, `-jobs 1`). Loopback
(DAC→ADC) verify of each lock-in lane is part of hardware bring-up (Batch 2).

## Notes / gotchas
Wire generated register ports by name (`<reg>_o` drive PL, `<reg>_i` return status). Keep the
`decouple` slot bypassed (`decouple_bypass` reset = 1). x and y both drive the one piezo tip-tilt
controller (two DAC channels).

## Progress log
- (append)
