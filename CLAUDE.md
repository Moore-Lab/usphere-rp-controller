# CLAUDE.md — `usphere-feedback-controller`

**What this is.** A two-board Red Pitaya (STEMlab **65-16 TI**) 4-channel feedback controller for the
Yale/Moore levitated **silica microsphere** — 3 CoM axes (x,y,z, ~100 Hz, lock-in → AOM/piezo) + 1
spin axis (10s kHz, freq-counter → EOM) — **replacing the NI PXIe-7856R FPGA**. It is built **on** the
`red-pitiya-feedback-controller` framework (reuse the RTL library, lock-in, sync, streaming core,
register codegen, and `rp_optomech`); generalizable improvements are contributed **back** upstream.

**Orient by reading (in order):**
1. `docs/SCOPE.md` — objective, boundaries, success criteria, gates (GATE 0 signed off).
2. `docs/ARCHITECTURE.md` — the delta over the framework: two boards, the 65-16 TI specifics, the
   three control planes, the data/control-access planes, the two-repo topology.
3. `docs/INTERFACES.md` — **frozen contracts** (registers, measurement, FIFO/record + drop-detection,
   host dtypes, DAQ, the SIMPLE-AI driver schema) + the path-ownership map. Do not edit a contract to
   fit code — that is a gate.
4. `docs/PLAN.md` + `docs/STATUS.md` — work packages, DAG, batches, acceptance checks; live state.
5. `roles/orchestrator.md` / `roles/worker.md` — how sessions coordinate.
6. `docs/DECISIONS.md` — why each choice was made (append-only).

**Directory map.**
```
regspec/specs/     board_a.yaml, board_b.yaml (WP-SPEC) — codegen source of truth
fpga/board_a/      Board A (x,y — slave) top + block design (WP-BD-A)
fpga/board_b/      Board B (z,spin — master) top + block design (WP-BD-B)
host/              MIMO loop (WP-MIMO-HOST), HDF5 streamer + DAQ plugin (WP-DAQ)
calibration/       actuator + coupling-matrix calibration (WP-CALIB)
docs/  roles/  tasks/   the workspace
```
The **driver** lives in `SIMPLE-AI/drivers/usphere_fpga/` (WP-DRIVER); framework changes live in
`red-pitiya-feedback-controller` (WP-ADCFS/FIFO/SYNC/DECOUPLE-STUB) — see INTERFACES §7.

**How to build / test (per package — see the task file's acceptance check).**
- RTL sims: `iverilog -o t.out <tb> <src> && vvp t.out` (Icarus). Framework sims: `scripts/run_sims.sh`.
- Register codegen: `python regspec/gen_all.py regspec/specs/<board>.yaml [--check]`.
- Bitstreams (**gated, device machine only**): `scripts/build_and_test.sh <board>` — Vivado ML
  2025.2.1, part `xc7z020clg400-1`, `launch_runs -jobs 1`, gate on **WNS ≥ 0**.
- Host: `pytest host/tests/…`. Driver: `cd SIMPLE-AI && uv run pytest … && uv run mypy --strict …`.

**House conventions (INTERFACES §8).** SI units at the driver boundary; PID gains `Q4.12` signed; port
naming `<reg>_o` (to PL) / `<reg>_i` (from PL); axis order `[x,y,z,spin]`; records little-endian,
`sample_count` MSB = sync flag; two clock domains per board (ADC/demod 62.5 MS/s valid-strobe,
fabric/DAC 125 MHz), one CDC at the measurement→control handoff. Reuse over reinvention. Framework
changes and all hardware/Vivado steps are **gates** — prepare and hand off; the human runs them.
