# STATUS — `usphere-feedback-controller`

The ledger. **Single writer: the orchestrator.** Workers report by appending to their `tasks/<id>.md`;
the orchestrator reconciles here. States: `ready` · `claimed` · `in-progress` · `blocked` ·
`in-review` · `done`.

_Initialized 2026-07-17 at GATE-1 (interfaces frozen). No package has been claimed yet — this is the
handoff state._

**2026-07-18 execution note.** Framework `red-pitiya-feedback-controller` imported as a git submodule at
`./red-pitiya-feedback-controller/` (it was absent; exists on GitHub). Local baseline **verified green**
(`scripts/check_all.sh`: codegen `--check` synced, 20 py tests, 16/16 Icarus sims). `lock_in` is built +
sim-tested upstream (A1 resolved: I/Q = int32) — the remaining lock_in work is a 62.5 MS/s adaptation
(folds into WP-ADCFS) + on-silicon on-band verify, **not** a from-scratch build. See `DECISIONS.md`
execution log. Batch 0 is unblocked and ready to dispatch; all states below unchanged.

| Package | State | Owner | Branch | Last update | Evidence |
|---------|-------|-------|--------|-------------|----------|
| WP-SPEC | ready | — | — | 2026-07-17 init | — |
| WP-ADCFS | ready | — | — | 2026-07-17 init | — |
| WP-FIFO | ready | — | — | 2026-07-17 init | — |
| WP-SYNC | ready | — | — | 2026-07-17 init | — |
| WP-DECOUPLE-STUB | ready | — | — | 2026-07-17 init | — |
| WP-BD-A | blocked | — | — | 2026-07-17 init | needs WP-SPEC, ADCFS, FIFO, SYNC, DECOUPLE-STUB |
| WP-BD-B | blocked | — | — | 2026-07-17 init | needs WP-SPEC, ADCFS, FIFO, SYNC, DECOUPLE-STUB |
| WP-MIMO-HOST | blocked | — | — | 2026-07-17 init | needs WP-SPEC, WP-FIFO |
| WP-DAQ | blocked | — | — | 2026-07-17 init | needs WP-SPEC, WP-FIFO |
| WP-DRIVER | blocked | — | — | 2026-07-17 init | needs WP-SPEC |
| WP-CALIB | blocked | — | — | 2026-07-17 init | needs WP-MIMO-HOST, WP-DAQ; commissioning-gated |

## Current ready batch (Batch 0)
WP-SPEC · WP-ADCFS · WP-FIFO · WP-SYNC · WP-DECOUPLE-STUB — disjoint owned paths, all
sim/codegen-verifiable, no hardware. Dispatch these first.

## Pending gates
GATE 2 (plan + workspace review) — **awaiting the human's review** on return. Downstream sessions may
begin Batch 0 from this frozen workspace; execution-time gates (framework merges, Vivado builds,
hardware bring-up, first closed loop per axis, calibration) remain in force per `PLAN.md`.
