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

## ADC bring-up — end of 2026-07-19 session. NOT YET CAPTURING.
**State:** bitstream builds clean (WNS +0.058, WHS +0.028, TNS/THS 0, all constraints verified as
actually applied), loads, register bank live, measurement pipeline running. **ADC still reads 0.**

**Confirmed fixed** (each was a real, independent fault):
| # | fault | evidence it is fixed |
|---|-------|----------------------|
| 1 | `adc_rst_o` held the ADC in reset (active-HIGH, not low) | ADC config now survives our bitstream |
| 2 | ADDCLKIN never generated (DCO looped back as its own input) | PLL + OBUFDS chain now present |
| 3 | ADC SPI config never applied (v0.94 overlay owns the master) | `scripts/adc_reconfig.sh`; `acquire` proves config persists |
| 4 | IDELAYCTRL fed 250 MHz (PS FCLK rates are BOOT-set, not bitstream-set) | **`idelay_ready = 1`** — was structurally impossible before |
| 5 | four constraints silently applying nothing | 0 × 12-4739 / 12-627 / 20-1307 in the log |

**Open — the front-end PLL does not lock** (`adc_debug_status = 0x02`: `idelay_ready=1`,
`pll_locked=0`, so `adc_en=0`, deserializer disabled, samples exactly 0). Everything statically
checkable is CORRECT and was verified on the routed checkpoint: flat fanin to `PLLE2_ADV/CLKIN1`
starts at the `dac_clk_i` port, the IBUF exists, RST comes from the proper reset tree, U18 is pinned
LVCMOS33 as the reference pins it, and an audit of **all 65** of our pin assignments against the
Z20_ll reference found **zero** conflicts. Adding the board clock-generator pins
(`clk_sel_o`/`pll_hi_o`/`pll_lo_o`, V17/U17/V15, values verbatim from the reference) did **not** fix
it. So U18 carries no usable clock under our bitstream although it demonstrably does under
RedPitaya's. Two candidates remain, which inspection cannot separate:
  (a) U18 is dead or gated under our bitstream;
  (b) U18 runs at a frequency putting the VCO out of range — `CLKFBOUT_MULT = 8`, so 62.5 MHz would
      give a 500 MHz VCO, below the PLLE2 minimum, and it could never lock however correct the wiring.
**In flight:** `localparam PLL_SRC_PS = 1` sources the PLL from PS FCLK_CLK0 (known live, 125 MHz).
If it locks, the fault is U18 and (b) is likely; if not, the fault is in adc_frontend_ll's PLL/reset.
This is a DIAGNOSTIC, not a shipping answer — a PS FCLK has far worse jitter than the crystal and it
clocks ADC sampling through ADDCLKIN, so it degrades SNR. Revert once U18 is understood.

**Also open, deliberately not papered over:**
- BUFG auto-inserted on the 500 MHz ADDCLKIN net exceeds its 2.155 ns min period (WPWS −0.155). The
  `(* CLOCK_BUFFER_TYPE = "NONE" *)` attempt did NOT take — the buffer is inserted **inside** the
  vendored PLL module (`u_adc_fe/i_pll/`), so the attribute was on the wrong side of the boundary.
  Needs a synthesis-side fix that does not edit the vendored file.
- Record rate is 20030/s where `gate_cycles_com=6250` at 62.5 MS/s implies 10000/s — an exact 2×,
  suggesting the gate counts fabric cycles not ADC strobes, contradicting INTERFACES §2. Cannot be
  judged until real samples flow (it was measured with a dead ADC path).
- Whether Fs is 62.5 or 125 MS/s deserves re-checking: it was measured via RedPitaya's `acquire` at
  "decimation 1", and if that tool floors decimation at 2 for LL boards the true rate is 125 MS/s —
  which would also change the DCO arithmetic and the 4.000 ns constraint. Re-derive from
  `adc_valid_count` once the front-end is alive.

### End-of-session state (2026-07-19, late) — READ THIS FIRST NEXT SESSION
**Board is left with RedPitaya's v0.94 bitstream loaded** (a known-good state; `acquire` works).
Our latest bitstream is at `fpga/board_a/vivado/.../impl_1/system_wrapper.bit`; deploy with
`scripts/deploy_board_a.sh`, then `python3 fpga/board_a/adc_diag.py` on the board.

**Latest hardware reading (our bitstream, PLL sourced from PS FCLK_CLK0):**
```
adc_debug_status = 0x07   pll_locked=1  idelay_ready=1  adc_en=1  dv_level=0  tog=0
adc_valid_count  = 0 pulses/s
adc_frame_debug  : bitslip_cnt=0 churn=0 dv_rise=0 a_changed=0 a_or=0x0000
```
= **diagnostic case D: the word clock never starts — no DCO returns from the ADC.**

**What is now PROVEN, not assumed:**
- The ADC is healthy, is correctly configured, and **its configuration survives our bitstream** —
  re-verified at end of session: load ours, then load v0.94 *without* `-C2`, and `acquire` returns a
  clean sine. So the SPI/config path and `adc_rst_o = 0` are both correct.
- Our PLL, reset tree, IDELAYCTRL and enable sequencer are all correct — they demonstrably work when
  the PLL is given a live reference (`pll_locked=1`, `idelay_ready=1`, `adc_en=1`).
- **U18 does not drive our PLL**, though RedPitaya's design locks from the same pin. Every static
  check passed: flat fanin to `CLKIN1` starts at `dac_clk_i`, the IBUF exists, the pin/IOSTANDARD
  match the reference, and an audit of all 65 pins found no conflict. Adding the board
  clock-generator pins (V17/U17/V15, reference values) changed nothing.

**The one remaining question: is ADDCLKIN actually leaving the FPGA?** Everything upstream of it is
verified good and everything downstream is dead, so the fault is at or immediately around that pin.

**Next experiments, in order of value:**
1. **Scope ADDCLKIN (V11/V10)** and U18 directly. This is now the fastest path — it settles both
   open questions in minutes and would have been cheaper than the last three build cycles.
2. **Measure U18 in fabric**: a counter clocked by `dac_clk_in` sampled against FCLK_CLK0, exposed in
   a debug register. Distinguishes "dead" from "alive at an unexpected frequency" — and if it is
   62.5 MHz, `CLKFBOUT_MULT = 8` puts the VCO at 500 MHz, below the PLLE2 minimum, which would
   explain the lock failure completely and mean the fix is a different MULT, not a different source.
3. **Re-derive Fs from `adc_valid_count`** once capture works. The 62.5000 MS/s figure came from
   RedPitaya's `acquire` at "decimation 1"; if that tool floors decimation at 2 for LL boards the
   real rate is 125 MS/s, which changes the DCO arithmetic and the 4.000 ns constraint.
4. The BUFG on ADDCLKIN is **still present** after three attempts (RTL attribute on the receiving
   wire, XDC net constraint, and the attribute on the vendored PLL's output port — all three applied
   nothing, silently, each producing a bit-identical design). It is probably NOT the blocker: a BUFG
   run 8% over spec degrades a clock rather than deleting it. Treat as secondary until (1) rules on it.

**Standing caution:** four separate edits this session appeared to succeed but changed nothing (a
CRLF-mismatched multi-line replace, and the three BUFG attempts). Verify every fix against the
implemented artefact — `grep` the netlist/report — never against the fact that the tool exited 0.
