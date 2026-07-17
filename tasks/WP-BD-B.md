# WP-BD-B — Board B block design (z, spin — master)

**Repo:** usphere-feedback-controller · **Branch:** `wp/WP-BD-B` · **Status:** docs/STATUS.md
**Owns (exclusive):** `fpga/board_b/**`.
**Depends on (must be `done`):** WP-SPEC, WP-ADCFS, WP-FIFO, WP-SYNC, WP-DECOUPLE-STUB.

## Objective
Assemble Board B (the **master**): generated `board_b_regs` + a **z `lock_in` lane** (→ AOM drive) +
a **spin `freq_counter` lane** (+ `lock_acquisition`, → EOM drive); `streaming_buffer`
(`words_per_record=6`); `sync_io` in **master** mode (its gate governs Board A); reserved inter-board
lane + bypassed `decouple`. Structural top + thin Vivado Tcl as in WP-BD-A.

## Interfaces consumed
INTERFACES §1 (board_b regs incl. `gate_cycles_spin`, lock regs), §2 (`lock_in` for z, `freq_counter`
for spin), §3 (record layout, 6 words), §7. ADC 62.5 MS/s. `sync_io` master.

## Interfaces provided
Loadable Board B bitstream; its `gate_done` is the multi-board master gate.

## Acceptance check (executable)
```
iverilog -o topB.out fpga/board_b/src/*.v <framework rtl paths> && vvp topB.out
scripts/build_and_test.sh board_b        # WNS >= 0   [Vivado + board GATE]
```
Pass = elaborates + meets timing. Spin lock + z lock-in loopback verify is Batch 2.

## Notes / gotchas
**Spin gate length / PLL:** at 10s-of-kHz a 100 µs gate yields few cycles → poor freq resolution.
Choose a longer `gate_cycles_spin` than the CoM gate, or use the framework's optional digital PLL for
sub-cycle tracking; validate against a known tone in loopback. This is the one open design choice in
this package (not a blocker).

## Progress log
- (append)
