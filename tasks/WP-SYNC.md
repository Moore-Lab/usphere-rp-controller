# WP-SYNC — sync_io + constraints retarget to S1/S2 Gen-2 + xc7z020  [FRAMEWORK · GATED]

**Repo:** red-pitiya-feedback-controller (upstream) · **Branch:** `wp/WP-SYNC` · **Status:** STATUS.md
**Owns (exclusive):** framework `rtl/infra/sync_io.v`, `constraints/red_pitaya.xdc`.
**Depends on:** none — Batch 0 root.

## Objective
The verified two-board sync targets original-gen SATA DAISY pins on a Zynq-7010. Retarget to the
**STEMlab 65-16 TI** (Gen 2): the S1/S2 daisy connectors (`Daisy_IO0..3` differential pairs, 1V8, up
to 500 Mb/s) and the `xc7z020clg400-1` part. Keep the 2-FF CDC + master/slave/retransmit logic;
update `IBUFDS/OBUFDS` instantiation, pin LOCs, and `set_false_path` for the new pins.

## Interfaces consumed / provided
Consumes `sync_control` bits (master/slave/retransmit). Provides `sync_reset`/`master_pulse`
distribution + the four top-level daisy ports WP-BD-A/B wire in.

## Acceptance check (executable)
```
iverilog -o sync.out rtl/tb/tb_sync_io.v rtl/infra/sync_io.v && vvp sync.out
vivado -mode batch -source fpga/drc_gen2.tcl          # XDC/part DRC — 0 errors  [Vivado GATE]
```
Pass = `tb_sync_io` green on the retargeted logic; the DRC script reports 0 errors for `xc7z020` with
the new XDC. **Upstream PR; merge with CI green (GATE).** *(Physical two-board bring-up is Batch 2.)*

## Notes / gotchas
Bring-up may use the **X-channel 2.0 Click Shield** (shared oscillator, out-of-the-box) rather than
direct S1/S2 (which can need a secondary-board HW mod). Note which path the XDC assumes in a comment;
the choice is a Batch-2 hardware gate, not this package.

## Progress log
- (append)
