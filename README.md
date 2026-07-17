# usphere-feedback-controller

Two-board Red Pitaya (**STEMlab 65-16 TI**) 4-channel real-time feedback controller for the Yale /
Moore-Lab optically levitated **silica microsphere** — 3 centre-of-mass axes (x, y, z; ~100 Hz;
lock-in → AOM / piezo tip-tilt) + 1 spin axis (10s kHz; freq-counter → EOM) — **replacing the NI
PXIe-7856R FPGA**. Built on the [`red-pitiya-feedback-controller`](https://github.com/Moore-Lab/red-pitiya-feedback-controller)
framework; generalizable pieces are contributed back upstream.

> **Status: workspace scaffold for autonomous multi-session build (Claude Code handoff).** No feature
> code is written yet — this repo currently holds the spec, contracts, plan, and role prompts. Start
> the build from `CLAUDE.md`.

## Start here
- **`CLAUDE.md`** — orientation (read first; auto-loaded each session).
- **`docs/SCOPE.md`** — objective, boundaries, success criteria, gates.
- **`docs/ARCHITECTURE.md`** — two boards, the 65-16 TI deltas, the three control planes, two-repo topology.
- **`docs/INTERFACES.md`** — the frozen contracts + path-ownership map.
- **`docs/PLAN.md`** + **`docs/STATUS.md`** — work packages, DAG, batches, acceptance checks; live state.
- **`roles/`** — orchestrator + worker execution protocol. **`docs/DECISIONS.md`** — why.

## Build the first batch
Dispatch **Batch 0** (disjoint, sim/codegen-verifiable, no hardware): `WP-SPEC`, `WP-ADCFS`,
`WP-FIFO`, `WP-SYNC`, `WP-DECOUPLE-STUB` (see `tasks/`). Framework changes and all Vivado/hardware
steps are **gates** — prepare and hand off; the human runs them on the device-connected machine.
