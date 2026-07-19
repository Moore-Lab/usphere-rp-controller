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
| WP-SYNC | in-review | — | wp/WP-SYNC (fw) | 2026-07-18 | **done** — real Z20_ll retarget (daisy V6/W6·U7/V7 out, T5/U5·T9/U10 in, DIFF_SSTL18_I, xc7z020); tb_sync_io 8/8 + check_all green → **PR #4** (+ Vivado DRC gate) |
| WP-BD-A | **done** + BD validates | orch | →master | 2026-07-19 | merged 286f0d7; io re-wired to _ll (8727ecf); **Vivado block design VALIDATES** (0 err) after xlconcat + diff_clock + OBUFDS + BD↔xdc port reconciliation (87ac885); **synthesis running**. Gates: synth/impl/timing + on-hw ISERDES tuning |
| WP-BD-B | **done** | orch | →master | 2026-07-18 | top+xdc merged c0e4734; block-design Tcl merged 8b680ef (WP-BD-B-TCL); elaborates green; gates: Vivado + WP-IO-LL io re-wire |
| WP-IO-LL | in-review | — | wp/WP-IO-LL (fw) | 2026-07-18 | serial-LVDS ADC deserial + dual DAC (adc_deserial_ll/dac_interface_ll), 125-14 default bit-identical; tb PASS (mutation-tested) + check_all 16/16 → **framework PR #5**. Gates: Vivado synth + **on-hw IDELAY/framing bring-up** (topology may need adc366x-style rework) |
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

## Batch 2 outcome (2026-07-18)
WP-SYNC done → **framework PR #4** (real Z20_ll retarget). WP-BD-A/B **merged** to master (both
iverilog-elaborate green vs the merged framework). **New finding:** the board tops still instantiate the
framework's 125-14 io models — the 65-16 TI needs a serial-LVDS ADC (ISERDES) + dual-parallel DAC io
layer → new package **WP-IO-LL** (template: RedPitaya `red_pitaya_top_ll.sv`). WP-BD-B's block-design
Tcl is also still to author.

## Remaining — all at the framework-merge / Vivado / hardware gates (software build complete)
1. **Merge framework PRs #4 (WP-SYNC) + #5 (WP-IO-LL)** — then bump the submodule and **re-wire WP-BD-A/B
   io** to `adc_deserial_ll`/`dac_interface_ll` (the last software step; gated on #5 merging first).
2. **Vivado** (device machine): DRC (`drc_gen2.tcl`) → per-board bitstream (`build.tcl`, WNS ≥ 0).
   WP-IO-LL bring-up: on-hardware IDELAY tap + frame alignment (topology may need adc366x-style rework).
3. **Hardware**: single-board 65-16 bring-up (**need its IP/hostname**) → two-board sync (**2nd 65-16**)
   → first closed loop on real optics, per axis → WP-CALIB (coupling matrix; commissioning).

## Pending gates
GATE 2 (plan + workspace review) — awaiting the human. **Upstream framework PRs** (WP-ADCFS/FIFO/
DECOUPLE-STUB) — awaiting the human. Vivado builds, hardware bring-up, first closed loop per axis, and
calibration remain in force per `PLAN.md`.

## Board A on real silicon — 2026-07-19
**Bitstream builds, loads, and the register bank is live.** Timing closes (WNS +0.184 / WHS +0.021);
the `.bit`→byte-swapped `.bin` conversion + FPGA-manager load works (`fpga0 = operating`); `magic`
reads `0xdeadbeef` and `scratch` round-trips over `/dev/mem` at `0x40000000`. The fix that unlocked
this was running fabric/AXI on **PS `FCLK_CLK0`** instead of the ADC's DCO (6aefb9f).
Deploy is now reproducible: `scripts/deploy_board_a.sh <bit> [root@ip]` (43537a6).

**ADC capture: diagnosed, fix in progress (WP-ADC-FE).** Loopback read `meas_mag = 0`; three
independent root causes found (DECISIONS 2026-07-19), any one sufficient:
1. `adc_rst_o = 1'b1` **held the ADC in reset** — the pin is active-HIGH; RedPitaya drives `0`.
2. `assign adc_dclk_o = adc_dclk_i` looped the ADC's own DCO back as its input — the ADC was **never
   given a reference clock**. Needs U18 → PLL → 500 MHz ADDCLKIN.
3. The ADC's **2-wire/16-bit mode (SPI reg `0x07`=0x4B) is not the power-on default**, and it is
   written through an SPI master that lives in RedPitaya's **v0.94 overlay** bitstream, at our own
   register base. → bring-up must run `scripts/adc_reconfig.sh` (v0.94 → `rp_power_on -C2` → ours).

**Hardware proven good, so the remaining fault is entirely ours:** under RedPitaya's own bitstream a
1 Vpp 1 kHz sine loops back as a clean ±15855-count sine on **both** channels (noise floor ±50), and
the sample rate measures **62.5000 MS/s exactly** — confirming `ADC_FS = 62.5e6` and pinning the
returned DCO at **250 MHz** (we deliberately constrain 4.000 ns, not RedPitaya's 8.000).

**Next:** land WP-ADC-FE (vendored `red_pitaya_pll_ll` + `adc366x_top` + wrapper), correct the two
items the fix must not miss (`adc_rst_o = 0`; DCO period 4.000), rebuild, deploy via the new ADC
handoff, and confirm `meas_mag` tracks drive amplitude. Then the same rework for Board B.
