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
| WP-SYNC | ready | — | wp/WP-SYNC (fw) | 2026-07-18 | **board pins acquired** from RedPitaya-FPGA Z20_ll (`sdc_ll/red_pitaya.xdc`): daisy out V6/W6·U7/V7, in T5/U5·T9/U10, DIFF_SSTL18_I, part xc7z020clg400-1 — ready to complete the real XDC retarget + prep Vivado DRC gate |
| WP-BD-A | blocked | — | — | 2026-07-18 | needs the 4 framework merges + WP-SPEC(done) |
| WP-BD-B | blocked | — | — | 2026-07-18 | needs the 4 framework merges + WP-SPEC(done) |
| WP-MIMO-HOST | **done** | orch | →master | 2026-07-18 | merged 9983047; 7 tests; fix 8285ccd (host never writes pid_setpoint_spin — ARCH invariant) |
| WP-DAQ | **done** (host) | orch | host→master | 2026-07-18 | host merged 62a8921 (13 pass/5 plugin-skip); plugin → **usphere-DAQ PR #1** (awaiting your merge) |
| WP-DRIVER | **done** | orch | wp/WP-DRIVER (SIMPLE-AI) | 2026-07-18 | rebuilt on pushed origin/main; green (36 tests + mypy --strict clean); → **SIMPLE-AI PR #1** (awaiting your merge) |
| WP-CALIB | blocked | — | — | 2026-07-18 | needs WP-MIMO-HOST, WP-DAQ; commissioning-gated |

## Batch 0 outcome (2026-07-18)
Executed via isolated worktrees + independent review. **WP-SPEC merged.** WP-ADCFS · WP-FIFO ·
WP-DECOUPLE-STUB green + code-complete → **PRs #1/#2/#3 opened** to Moore-Lab/red-pitiya-feedback-controller,
awaiting the human review + merge (framework CI runs). WP-SYNC blocked on the 65-16 board-definition
files (real S1/S2 pin/part retarget can't be done without them). Details in `DECISIONS.md`.

## Batch 1 — complete (2026-07-18, workflow w3wzb9sdt)
All three green. WP-MIMO-HOST + WP-DAQ(host) **merged to master** (full host suite: 13 pass / 5
plugin-skip). WP-DRIVER (SIMPLE-AI) + the WP-DAQ RP_FEEDBACK plugin (usphere-DAQ) are green on branches
in **their own repos**, awaiting the human's merge (those repos hold the user's WIP — not auto-merged).

## Next: Batch 2 (block designs, then hardware)
Framework PRs **#1–#3 MERGED** into red-pitiya-feedback-controller `main` (eb23839). WP-SYNC is now
**unblocked** (Z20_ll board pins acquired). Remaining pre-hardware work: **complete WP-SYNC's real XDC
retarget** + **build WP-BD-A/B** against the merged framework (bump the submodule to eb23839 first).
Then the hardware gates: Vivado bitstream (WNS ≥ 0) → single-board 65-16 bring-up (need its IP) →
two-board (2nd 65-16) → first closed loop per axis.

## Pending gates
GATE 2 (plan + workspace review) — awaiting the human. **Upstream framework PRs** (WP-ADCFS/FIFO/
DECOUPLE-STUB) — awaiting the human. Vivado builds, hardware bring-up, first closed loop per axis, and
calibration remain in force per `PLAN.md`.
