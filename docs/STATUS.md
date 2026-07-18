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
| WP-SPEC | **done** | orch | wp/WP-SPEC→master | 2026-07-18 | merged 1f66689; acceptance + verify_regs green; == INTERFACES §1 (A:37 regs, B:41) |
| WP-ADCFS | in-review | — | wp/WP-ADCFS (fw) | 2026-07-18 | green: 16/16 sims @ADC_FS=62.5e6, default 125e6 bit-identical; **awaiting upstream PR gate** |
| WP-FIFO | in-review | — | wp/WP-FIFO (fw) | 2026-07-18 | green: §3 words_per_record 7/6 + drop_count/read_count + overwrite-oldest; only consumer is its own tb; **awaiting PR gate** |
| WP-DECOUPLE-STUB | in-review | — | wp/WP-DECOUPLE-STUB (fw) | 2026-07-18 | green: bit-exact bypass + 2×2 product; Q4.12 coeffs; **awaiting PR gate** |
| WP-SYNC | blocked | — | wp/WP-SYNC (fw) | 2026-07-18 | tb_sync_io green but RTL/XDC bit-identical (documentary); **real S1/S2 + xc7z020 retarget needs the 65-16 board-definition files + Vivado (Batch 2)** |
| WP-BD-A | blocked | — | — | 2026-07-18 | needs the 4 framework merges + WP-SPEC(done) |
| WP-BD-B | blocked | — | — | 2026-07-18 | needs the 4 framework merges + WP-SPEC(done) |
| WP-MIMO-HOST | in-progress | orch | wp/WP-MIMO-HOST | 2026-07-18 | Batch 1 dispatched (workflow w3wzb9sdt) |
| WP-DAQ | in-progress | orch | wp/WP-DAQ | 2026-07-18 | Batch 1 dispatched (host + usphere-DAQ plugin) |
| WP-DRIVER | in-progress | orch | wp/WP-DRIVER | 2026-07-18 | Batch 1 dispatched (SIMPLE-AI driver) |
| WP-CALIB | blocked | — | — | 2026-07-18 | needs WP-MIMO-HOST, WP-DAQ; commissioning-gated |

## Batch 0 outcome (2026-07-18)
Executed via isolated worktrees + independent review. **WP-SPEC merged.** WP-ADCFS · WP-FIFO ·
WP-DECOUPLE-STUB green + code-complete → **PRs #1/#2/#3 opened** to Moore-Lab/red-pitiya-feedback-controller,
awaiting the human review + merge (framework CI runs). WP-SYNC blocked on the 65-16 board-definition
files (real S1/S2 pin/part retarget can't be done without them). Details in `DECISIONS.md`.

## Batch 1 — in-progress (dispatched 2026-07-18, workflow w3wzb9sdt)
WP-MIMO-HOST · WP-DAQ · WP-DRIVER — building in isolated worktrees (host loop + HDF5/DAQ + SIMPLE-AI
driver), no hardware. (WP-BD-A/B still need the four framework merges.)

## Pending gates
GATE 2 (plan + workspace review) — awaiting the human. **Upstream framework PRs** (WP-ADCFS/FIFO/
DECOUPLE-STUB) — awaiting the human. Vivado builds, hardware bring-up, first closed loop per axis, and
calibration remain in force per `PLAN.md`.
