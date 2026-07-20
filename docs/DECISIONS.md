# DECISIONS — `usphere-feedback-controller`

Append-only. Each entry: decision · context · alternatives · rationale · date. Assumptions and gate
outcomes land here too.

---

## Gate log
- **2026-07-17 — GATE 0 (scope) SIGNED OFF** by Lucas. `docs/SCOPE.md` accepted.
- **2026-07-17 — GATE 1 (interface freeze):** contracts in `docs/INTERFACES.md` frozen for parallel
  work. Changing any is a gate.
- **2026-07-17 — GATE 2 (plan + workspace review): PENDING.** Workspace authored under delegated
  approval (author asleep, instructed to ready everything for the Claude Code handoff). Downstream
  sessions may start Batch 0; execution-time gates remain in force.

---

## D1 — Board: STEMlab 65-16 TI (×2)
**Context:** brief said "65-16"; the framework baseline is the 125-14. **Alternatives:** 125-14
(14-bit, sync-verified), SDRlab 122-16 (16-bit but AC-coupled + no clock sync). **Rationale:** the
65-16 TI is 16-bit (resolution win), **DC-coupled** (required for ~100 Hz CoM), Zynq-7020 (headroom),
and supports clock+trigger sync over S1/S2. Costs: 62.5 MS/s ADC ≠ 125 MHz fabric/DAC (→ D-port), and
a 7010→7020 / SATA→S1-S2 retarget. SDRlab rejected (AC-coupled, no clock sync).

## D2 — New repo consuming the framework, bidirectional flow
**Context:** dedicated to the microsphere system, but generalizable tools will emerge. **Alternatives:**
a new `examples/` dir inside the framework; a fork. **Rationale:** mirror how the spin controller is
its own repo. Generalizable outputs (62.5 MS/s parameterization, FIFO/drop, Gen-2 sync, decouple stub)
are **contributed upstream** as part of each package's DoD; framework changes are gated + mirrored.

## D3 — Channel↔board map; Board B master
x,y on Board A (one piezo tip-tilt controller drives both); z + spin on Board B. **Board B is master**
because it carries the already-verified spin loop. Axis order `[x,y,z,spin]` everywhere.

## D4 — MIMO coupling on the host first; on-FPGA reserved
**Context:** author asked whether inter-board data sharing improves cross-talk cancellation.
**Decision:** v1 = host-side 4×4 K matrix (per-axis inner loops on PL; boards share clock+trigger
only). **Reserve** an inter-board data lane + a **bypassed** `decouple` block so an on-FPGA upgrade is
a wire-up. **Rationale:** the host loop is how the coupling is first *measured* and suffices for
static/slow terms (CoM damping ~ seconds ≫ ~1 ms network latency); committing to on-FPGA before
characterization would over-build. Cross-talk characterized at commissioning (WP-CALIB); FPGA modified
then if in-band deterministic cancellation is needed.

## D5 — CoM measurement = lock-in on a dither; 10 kSa/s loop
"Oversample a dither → 10 kSa/s" = I/Q demod against the channel reference NCO, gate-accumulated over
~100 µs → one sample/gate = 10 kSa/s, which clocks the CoM PID. The reference NCO **is** the dither.
10 kHz loop vs ~100 Hz resonance = 100× oversampling.

## D6 — Spin stays a fast PL loop; gate length / PLL deferred to the plan
Spin is MHz/kHz-class and noise-sensitive → PL loop; the host reads spin frequency only. At 10s-of-kHz
a 100 µs gate gives few cycles (poor resolution) → WP-BD-B chooses a longer spin gate or the optional
digital PLL, validated against a known tone. Not a blocker.

## D7 — FIFO that never stalls the writer + explicit drop accounting
Circular BRAM, FIFO-ordered for the host, **overwrite-oldest** on overrun (never stall the real-time
writer). PL keeps `write_count` + `drop_count`; host writes `read_count`; host also checks
`sample_count` gaps. Back-pressure deliberately rejected (dangerous in a control loop).

## D8 — Record content: {I, Q, magnitude, drive} per CoM channel; {freq, amplitude, drive} for spin
Per-board records, one per gate. **Log the DAC drive** per channel (for tuning + AI observability).
Field widths frozen in INTERFACES §3. **Assumption A1:** the built `lock_in` I/Q width ≤ int32 — to be
confirmed in WP-SPEC; if wider, widen the record fields (a contract change → gate).

## D9 — usphere-DAQ: bulk stream into the same-run HDF5, ms-level alignment, no NI sync line
The 10 kSa/s stream → a per-board time-series dataset in the same run's HDF5 (+ a thin scalar poll for
the GUI via the existing plugin protocol). **Only ms-level** alignment to the NI-6363 (common
run-start timestamp); **no** hardware sync line. Tight/fast synchronized acquisition is future work on
an additional daisy-chained Red Pitaya — explicitly out of scope here.

## D10 — Integration = SIMPLE-AI Layer-2 driver
Expose the instrument as one driver in `SIMPLE-AI/drivers/usphere_fpga/` (mirroring `edwards_tic/`),
wrapping both boards, declaring every control + status field in SI units → the human control panel and
the AI share one surface; state into proprioception (Commanded/Measured/Inferred). Driver lives in the
SIMPLE-AI repo (one-driver-per-instrument), not the FPGA repo — open to relocating on request.

## D11 — Toolchain
Vivado ML 2025.2.1 (Zynq-7000 device files, part `xc7z020clg400-1`); Icarus Verilog for sims; Python 3
(+PyYAML, numpy, pytest) on the dev host; stdlib Python on the boards. Vivado + boards live only on the
device-connected machine (all Vivado/hardware steps are gates).

---

## Open assumptions to confirm
- **A1** — `lock_in` I/Q output width ≤ int32 (D8; confirm in WP-SPEC). — **RESOLVED 2026-07-18:**
  `rtl/measurement/lock_in.v` outputs `i_out`/`q_out`/`error_count` as `signed [31:0]`, `amplitude`
  `[15:0]`; frozen record dtypes hold, no contract change. See execution log below.
- **A2** — Two-board sync path: X-channel 2.0 Click Shield (out-of-the-box) vs direct S1/S2 (possible
  secondary-board HW mod). Resolved at Batch-2 hardware bring-up (WP-SYNC notes both).
- **A3** — EOM controller model (author didn't recall) — needs a linear-V input; confirm at WP-CALIB.

---

## Execution log — 2026-07-18 (handoff start, Claude Code session)

- **Framework acquired.** `red-pitiya-feedback-controller` was **not present** on the device machine
  (the plan assumed it consumable as-is). Confirmed it exists at
  `github.com/Moore-Lab/red-pitiya-feedback-controller` (public, `main`) and **imported it as a git
  submodule** at `./red-pitiya-feedback-controller/` (Lucas: "import as a git module") rather than a
  loose sibling clone. Consequence for the topology: framework-package workers
  (WP-ADCFS/FIFO/SYNC/DECOUPLE-STUB) branch the submodule's own remote and open **upstream PRs** from
  there; the merge stays a gate. INTERFACES §7 framework paths resolve under
  `red-pitiya-feedback-controller/`.
- **Local baseline VERIFIED GREEN.** `scripts/check_all.sh` on this machine: codegen `--check` in sync
  for all 3 specs; 20 python tests pass (regspec engine + host package); **16/16 Icarus sims** pass
  (incl. `tb_lock_in`, `tb_streaming_buffer`, `tb_sync_io`, `tb_lane_datapath`, `tb_lane_closed_loop`).
  Toolchain: Python 3.9.5 (numpy 1.26.4, PyYAML, pytest 7.2.1) + Icarus 11.0. Reuse foundation runs
  here; no hardware touched.
- **Correction to the handoff premise — lock_in is BUILT + sim-tested, NOT unbuilt.** Framework WP-5 is
  done (`tb_lock_in` PASS, ~130,000× out-of-band rejection); `rtl/measurement/lock_in.v` conforms to
  the frozen measurement interface and already carries `sync_reset`/`sync_slave_mode` (Board B master
  governs Board A's gate). The earlier "lock_in unbuilt even upstream" read came from a stale GitHub
  status blurb, not the code. **Remaining lock_in work is an adaptation, not a build:** (1) 62.5 MS/s
  valid-strobe demod — accumulate on the ADC strobe and advance the reference NCO in the ADC-sample
  domain instead of every 125 MHz cycle (currently `lock_in.v` accumulates every fabric cycle) — this
  lives inside **WP-ADCFS**; (2) on-silicon on-band verification (lock_in has never run on any hardware;
  the spin controller doesn't use it) — SCOPE risk #3 becomes its acceptance gate. Final scope
  structuring (fold into WP-ADCFS vs a dedicated adapt/refine WP) pending Lucas' confirmation.
- **streaming_buffer confirmed as WP-FIFO assumes.** Framework `rtl/infra/streaming_buffer.v` hard-codes
  a 4×32-bit spin record `{freq_raw,freq_dec,amp_raw,amp_dec}`; only `DEPTH_LOG2` is parameterized; no
  `write_count`/`read_count`/`drop_count` (overrun is host-inferred from `sample_count` gaps). Framework
  STATUS lists record-width parameterization as an open follow-up. WP-FIFO (param `words_per_record`
  7/6 + hardware drop accounting + overwrite-oldest) is correctly scoped, real work.
- **Hardware inventory (reachable now).** 1× STEMlab 65-16 TI on the network (IP/hostname TBD — no 65-16
  config exists on disk yet); 2× 125-14 = the spin-controller's verified pair (master `192.168.8.220`,
  slave `192.168.8.159`, daemon TCP:9001, SSH-key auth) usable as a live regression baseline; 2nd 65-16
  arriving later (gates true two-board 65-16 bring-up). Extends A2.

### Batch 0 executed (2026-07-18) — 5 workers, isolated worktrees, self-verify + independent review
- **WP-SPEC — DONE, merged to master (1f66689).** `board_a.yaml` (37 regs) + `board_b.yaml` (41 regs)
  → generated regfiles/host-py/docs + `fpga/verify_regs.py`; register set == INTERFACES §1 exactly
  (names/access/fields/const values). Framework submodule untouched. Independent review: ready.
- **WP-ADCFS — GREEN, awaiting upstream PR gate.** `ADC_FS` parameter (STROBE_DIV) decouples the ADC
  strobe from the 125 MHz fabric; default `ADC_FS=125e6` bit-identical (16/16 sims), `ADC_FS=62.5e6`
  lane counts invariant. lock_in/freq_counter now gate on the ADC strobe (the folded lock_in adaptation).
- **WP-FIFO — GREEN, awaiting upstream PR gate.** `streaming_buffer` parameterized `WORDS_PER_RECORD`
  (7/A, 6/B), host-written `read_count`, `drop_count`, overwrite-oldest (never stalls), trailing
  `sample_count` word MSB = sync_flag per §3. Confirmed the ONLY framework instantiator is its own tb
  → framework CI stays green. The record-layout change is §3-mandated (not a regression).
- **WP-DECOUPLE-STUB — GREEN, awaiting upstream PR gate.** New `decouple.v` + tb: bit-exact bypass
  (reset default `decouple_bypass=1`), 2×2 fixed-point product when un-bypassed.
- **Framework PRs opened (2026-07-18)** to Moore-Lab/red-pitiya-feedback-controller (gate — human
  reviews/merges after CI): [#1 WP-ADCFS], [#2 WP-FIFO], [#3 WP-DECOUPLE-STUB]. Branches pushed via the
  Git Credential Manager; PRs created through the GitHub API with Lucas' cached credential (no token
  stored). I do not self-merge upstream.
- **WP-SYNC — BLOCKED on the 65-16 board-definition files.** `tb_sync_io` green but `sync_io.v` is
  comment-only (RTL bit-identical) and `red_pitaya.xdc` keeps the Gen-1 LOCs (T12/U12/P14/R14,
  DIFF_HSTL_I_18). The real S1/S2 pin + `xc7z020` retarget cannot be done without an authoritative
  STEMlab 65-16 TI Vivado board file; deferred to Batch 2 (hardware). `fpga/drc_gen2.tcl` authored for
  the human to run under Vivado (gate).

### Decisions/assumptions from Batch 0
- **decouple_coeff fixed-point = Q4.12 signed** (matches PID `pid_gains`, §8). Worker-chosen; the
  contract left it open. To be **re-frozen when the on-FPGA MIMO plane is activated** (Plane 3, future).
- **Contract clarifications — APPLIED + re-frozen 2026-07-18** (Lucas approved all 3; no generated code changed):
  (1) `gate_cycles_com`/`gate_cycles_spin` count **ADC samples** (post-WP-ADCFS strobe domain), not
  "fabric cycles" — 6250 samples @62.5 MS/s = 100 µs = 10 kSa/s; INTERFACES §1 wording to fix. (2) §7
  ownership: fold `rtl/measurement/{lock_in,freq_counter}.v` under WP-ADCFS (the lock_in 62.5 MS/s
  adaptation) — no other package claims them. (3) §1 authoring note: CoM lanes are authored as flat
  axis-letter register lists, because the framework codegen's `channels:` expansion only substitutes a
  numeric suffix (`_0/_1`) and would violate the frozen `_x/_y/_z` names. None change any generated
  code; all are wording/ownership precision.

### Batch 1 executed (2026-07-18) — 3 workers, isolated worktrees, self-verify + independent review
- **WP-MIMO-HOST — DONE, merged (9983047).** Plane-2 host loop: 4×4 K over [x,y,z,spin], wrap-aware ring
  drain, drop handshake (write `buffer_read_count`, read `buffer_drop_count`, host `sample_count`-gap).
  **Review caught an ARCHITECTURE-invariant violation** (the loop wrote `pid_setpoint_spin`, closing a
  host loop on spin — forbidden by ARCH §55-56/§155-156). **Fixed (8285ccd):** the loop writes only
  x/y/z setpoints; spin stays a measurement/coupling INPUT only; new test `test_step_never_writes_spin_setpoint`
  guards it (verified load-bearing). 7 tests pass.
- **WP-DAQ — DONE (host), merged (62a8921).** Bulk HDF5 streamer (`/beads/rp_stream/board_{a,b}`, frozen
  dtypes + attrs) + record drain/drop handshake. Post-merge integration fix: `test_streamer.py` had
  hardcoded the worktree layout for the plugin; now the 5 plugin tests skip cleanly when `daq_rp_feedback`
  isn't importable (it lives in usphere-DAQ). Master host suite: **13 pass / 5 skip.** The `RP_FEEDBACK`
  scalar plugin + `daq_core` registration are on branch `wp/WP-DAQ` in **usphere-DAQ** (that repo's merge).
- **PR handoff (2026-07-18, Lucas: "open PRs in both"):** usphere-DAQ plugin pushed + **PR #1 opened**
  (clean, 1 commit). SIMPLE-AI driver PR **held**: `wp/WP-DRIVER` is 17 commits ahead of `origin/main`
  because Lucas' local SIMPLE-AI `main` has 15 unpushed commits, AND the driver depends on schema
  evolution in those commits (`StatusField(column=…)` — verified: rebuilding on `origin/main` fails with
  14 mypy errors + a collection error). So the driver cannot PR against `origin/main` until Lucas pushes
  his SIMPLE-AI main. Branch left green + verified on his local main (36 tests + mypy strict). I did NOT
  push his unpushed work. Decision pending: push SIMPLE-AI main then PR, or merge the branch locally.
- **WP-DRIVER — GREEN, on branch `wp/WP-DRIVER` in SIMPLE-AI.** One SIMPLE-AI Layer-2 driver wrapping both
  boards; §6 surface (actions + status, SI, keyword-only, read_* hit device); sim transport. 36 tests +
  `mypy --strict` clean. Not merged (SIMPLE-AI holds the user's WIP — human merge).
- **Follow-ups (minor, non-blocking, to apply on the branches before their merges):** (a) WP-DRIVER schema
  gains `Range(high=8)` vs Q4.12 true max `7.999755859375` — tighten the bound; (b) `read_drive` uses the
  ADC LSB scale, not the DAC scale — cosmetic until WP-CALIB; (c) CoM `set_setpoint` unclamped past ±1 V.

### 2026-07-18 (later) — framework merged, PRs closed out, 65-16 board pins acquired
- **Framework PRs #1–#3 MERGED** by Lucas into `red-pitiya-feedback-controller` main (eb23839:
  merges of WP-ADCFS, WP-FIFO, WP-DECOUPLE-STUB). WP-BD-A/B now buildable against the merged RTL
  (bump the submodule pointer to eb23839 before WP-BD).
- **SIMPLE-AI driver resolved.** Lucas pushed his SIMPLE-AI main (origin/main → ddd55e8, now carries
  the `StatusField(column=)` schema the driver needs). Rebuilt `wp/WP-DRIVER` on the current origin/main
  (2 commits), re-verified green (36 pytest + mypy --strict clean via ephemeral mypy — mypy is not in
  origin/main's locked deps, but the code types clean), pushed, opened **SIMPLE-AI PR #1**. usphere-DAQ
  plugin = **PR #1** there. All package PRs are now open/merged.
- **65-16 TI (Z20_ll) board pins acquired.** The active FPGA sources are in the separate repo
  **RedPitaya/RedPitaya-FPGA** (the main RedPitaya repo's `fpga/` is only an archived bitstream). Cloned
  `Release-2025.2` (matches Vivado 2025.2.1). The 65-16 TI builds as **Z20_ll**, part
  **`xc7z020clg400-1`**, board pins in **`sdc_ll/red_pitaya.xdc`**. Sync/daisy ("SATA") connector:
  `daisy_p_o/n_o[0]`=V6/W6, `[1]`=U7/V7 (outputs), `daisy_p_i/n_i[0]`=T5/U5, `[1]`=T9/U10 (inputs),
  IOSTANDARD `DIFF_SSTL18_I`; plus `out_sync_o`=Y16 and `exp_p/n_io[0..10]` (E1 GPIO = the reserved
  inter-board data lane). These replace the framework's Gen-1 daisy LOCs (T12/U12, P14/R14) in WP-SYNC.
  Note: our docs say "S1/S2"; Red Pitaya's board file calls it the daisy/SATA connector — same pins.

### Batch 2 executed (2026-07-18) — WP-SYNC + WP-BD-A/B, isolated worktrees, independent review
- **WP-SYNC — DONE → framework PR #4.** Real Gen-2 Z20_ll retarget: daisy pins V6/W6·U7/V7 (out),
  T5/U5·T9/U10 (in), IOSTANDARD DIFF_SSTL18_I, part xc7z020clg400-1; 2-FF CDC + master/slave/retransmit
  algorithm unchanged; `fpga/drc_gen2.tcl` for the Vivado DRC gate. tb_sync_io 8/8, check_all green.
- **WP-BD-A — DONE, merged (286f0d7).** Board A (slave x,y): structural top wiring board_a_regs + 2 CoM
  lock-in lanes + streaming_buffer(7) + sync_io(slave) + bypassed decouple, ADC_FS strobe (STROBE_DIV=2);
  full BD/project/build Tcl + Z20_ll xdc. iverilog smoke-elaboration green vs real merged framework RTL
  (verified non-stubbed). §1/§2/§3/§8 conform; pins verbatim from the board file.
- **WP-BD-B — DONE, merged (c0e4734).** Board B (master z,spin): top with z lock-in + spin freq-counter
  lanes + streaming_buffer(6) + sync_io(master) + bypassed decouple. Elaborates green. **Gap: its
  block-design Tcl is not yet authored** (only top + xdc + elaborate.sh) — author it (mirror WP-BD-A)
  before the Vivado gate.
- **NEW REQUIRED PACKAGE — WP-IO-LL (framework, gated).** The board tops reuse the framework's **125-14**
  io models, but the **65-16 TI io is fundamentally different** (confirmed from `sdc_ll/red_pitaya.xdc`):
  the ADC is **serial-LVDS** — `adc_data_i[lane][±]` = 2 differential data lanes/channel + `adc_dclk`
  (data clk) + `adc_fclk` (frame clk) → needs **ISERDES deserialization**; the DAC is **dual parallel
  14-bit** (`dac_data_o[13:0]` + `dac_wrta/b_o`). The framework `adc_interface.v`/`dac_interface.v` do not
  match. **A routable 65-16 bitstream requires a new io layer** modeled on RedPitaya's
  `prj/logic/rtl/red_pitaya_top_ll.sv` (the "_ll"/Z20_ll reference in RedPitaya-FPGA). This is the real
  remaining pre-bitstream work; WP-BD-A/B then re-wire their io to it. Not a defect in WP-BD — honestly
  escalated by the workers, who composed against the current frozen io contract and elaborate clean.
- **WP-IO-LL BUILT (framework PR #5) + WP-BD-B-TCL merged (8b680ef).** `adc_deserial_ll.v` (serial-LVDS
  2-lane/ch deserialize -> signed 16-bit `adc_a`/`adc_b` + `adc_valid`, same datapath contract) +
  `dac_interface_ll.v` (dual parallel + wrt strobes); `adc_interface.v` parameterized (125-14 default
  bit-identical, check_all 16/16). tb uses `sim_primitives_ll.v` (-DSIM behavioral ISERDES/IDELAY --
  Icarus can't run the real primitives); mutation-tested non-vacuous. **Honest limits (device gate):**
  (1) ISERDESE2/IDELAYE2 + IDELAY tap tuning are Vivado-synthesis + on-hardware bring-up; (2) the
  deserializer framing drives `adc_fclk` directly as the ISERDES word clock, whereas RedPitaya's
  `adc366x_top` serializes fclk as a 5th BITSLIP-aligned lane -- a self-consistent simplification that
  **may need rework at bring-up**. WP-BD-B block-design Tcl authored (mirrors board_a; BRAM for 6-word
  records; MASTER sync). **Sequencing:** re-wire WP-BD-A/B io to the `_ll` modules AFTER PR #5 merges +
  submodule re-bump (avoids coupling the boards to an unmerged branch).

### 2026-07-18 — Vivado bring-up started on the device machine (loopback available)
Lucas merged framework PRs #4+#5, wired a DAC1->ADC1 / DAC2->ADC2 loopback, and enabled testing.
Submodule bumped to merged framework (`_ll` io available); WP-BD-A/B **re-wired to the `_ll` serial-ADC/
dual-DAC io** and merged (elaborate green). **Vivado 2025.2.1 confirmed on this machine**
(`C:\AMDDesignTools\2025.2.1\Vivado`). Ran real `validate_bd_design` passes on Board A and drove the BD
bring-up:
- **Fixed:** the `xlconcat` lane wiring (two IBUFDS on one 2-bit bus, `BD 5-676`); confirmed
  `adc_dclk = 125 MHz` (RedPitaya `sdc_ll` `create_clock -period 8.0`).
- **Open (interconnected hardware bring-up, deferred to device):** (1) `util_ds_buf`->`clk_wiz` FREQ_HZ
  needs a `diff_clock_rtl` interface port (FREQ_HZ is read-only on port/IBUF_OUT/CLK_IN_D); (2) the
  BD-wrapper (`system_wrapper`) port names must be reconciled with `board_a.xdc` (the xdc names the
  RTL-top ports, not the BD ports) — a systematic pass across all IO; (3) MMCM VCO/phase, the 250 MHz
  ISERDES bit clock, and IDELAY/BITSLIP tap tuning are on-hardware bring-up.
**Assessment:** the software is complete + integrated; a routable Board-A bitstream is genuine iterative
FPGA integration that converges far faster with the board in the loop (timing + ISERDES tuning), and the
loopback test is blocked on the **65-16 IP/hostname** (still not provided).

### 2026-07-19 — Board A driven through Vivado to place-and-route; timing diagnosed + fixed
Drove the full Vivado flow on this machine (2025.2.1): **BD validates → synthesis passes (0 err, real
ISERDESE2/IDELAYE2/MMCM primitives) → place-and-route completes**. First bitstream attempt failed on:
- **DAC LOC bug** (xdc `dac_data_o[ 0]` alignment space didn't match port `[0]`; DRC UCIO-1) — **fixed**
  (e87e89a).
- **Timing WNS -5.19 ns.** Worst path precisely: `u_lockin/acc_i_reg -> amplitude_reg` (13.1 ns combi),
  path group = 125 MHz fabric. It is the **lock_in magnitude datapath** (acc -> abs -> alpha-max-beta-min
  -> amplitude) as one long chain. `lock_in` was NEVER hardware-timing-closed before (the 125-14 used
  freq_counter), so this is a genuine new finding. **Fix: pipeline it** — framework change on
  `wp/WP-LOCKIN-PIPE` (6812081): N=4 stages, same values delayed 4 cycles, `tb_lock_in` + check_all green.
  **This is a gated framework change** — surface as an upstream PR after timing is confirmed.
- **Clocking cleanup** (this repo, create_block_design.tcl + board_a.xdc): run the fabric on the single
  buffered `adc_dclk` (not a separate MMCM `clk_out1`) to kill a spurious 125 MHz↔125 MHz CDC (-4.46 ns);
  declare `adc_fclk` and mark the ADC clocks asynchronous to the fabric (the ISERDES cross-domain paths
  are IDELAY/BITSLIP-tuned on hardware, not by static timing).
Re-running the full build with all fixes to confirm timing closes (WNS ≥ 0) → first loadable Board-A
bitstream. Loopback test still needs the **65-16 IP**.

### Contract-vs-reality: the streaming host API (§4) — RECONCILE
Both WP-MIMO-HOST and WP-DAQ independently found that INTERFACES §4's named host API
(`StreamReader.drain()`, `reader.consumed`, `board.write_reg`) does **not** exist as written: the framework
`rp_optomech.StreamReader` models records as whole 32-bit words and **cannot decode the §3 packed 16/32-bit
records**, and `BoardSession` exposes `write`, not `write_reg`. Each package built its own record-stream
(MIMO `BoardStream`, DAQ `RecordStream` in `host/stream_drain.py`). **Reconciliation options (open):**
(A) correct §4 to the built reality — the record-stream + drop handshake live in `host/stream_drain.py`
(`RecordStream`, `board.write`), and dedup WP-MIMO-HOST to import it (single implementation); or (B) a
framework PR teaching `rp_optomech.StreamReader` to decode parameterized/packed records + `drain/consumed`
(keeps §4's original wording, gated upstream). Duplication (two record-stream classes) is tracked either way.

### The 65-16 ADC front-end: three root causes for `meas_mag == 0` (2026-07-19)
Loopback (DAC1→ADC1, DAC2→ADC2) read `meas_i/q/mag = 0` at every drive level. Investigating the
board (`192.168.8.137`, ecosystem 2.07, `profiles -i` = **29** = 65-16 TI, `profiles -f` = `z20_125_ll`)
against RedPitaya's own Release-2025.2 sources found **three independent faults**, any one of which
alone produces exactly zero:

1. **We held the ADC in reset.** `board_a_top.v:266` drove `adc_rst_o = 1'b1` with the comment
   "not held in reset (active-low)". That polarity assumption is **wrong**: RedPitaya's working
   `red_pitaya_top_ll.sv:349` drives `assign adc_rst_o = 1'b0`. The pin is active-high (T17,
   ADC_RESET). → **must drive 0.** This also wipes fault 3 below every time our bitstream loads.
2. **We never clocked the ADC.** `board_a_top.v:260` had `assign adc_dclk_o = adc_dclk_i` — looping
   the ADC's own returned DCO back as its input clock, so the ADC was never given a reference and
   never serialized. The real chain is: U18 125 MHz → PLL → **500 MHz out to ADDCLKIN**; the DCO that
   comes *back* clocks the ISERDES. → WP-ADC-FE adopts RedPitaya's `red_pitaya_pll_ll` + `adc366x_top`.
3. **The ADC needs an SPI configuration that is not its power-on default**, and that config is applied
   over an **FPGA-resident SPI master** — `/opt/redpitaya/lib/configs/ADC3663-65.xml` writes via
   `/dev/mem` at `fpga_base 0x40000000` + device offset `0x50`. Registers: `0x00`=1,0 (reset),
   **`0x07`=0x4B (enable 2-wire / 16-bit mode)**, `0x13`=1,0 (E-FUSE LD), `0x19`=0x10 (FCLK DIV),
   `0x1B`=0x88 (bit mapper). The 2-wire/16-bit mode is precisely what our 5-lane (frame + 2×2 data)
   deserializer assumes, so **without it the lane mapping is meaningless.**
   The SPI master is **not** in RedPitaya's main bitstream (`red_pitaya_top_ll.sv:117`: *"SPI to ADC
   not instantiated. ADC setup will be done by loading v0.94"*) — it lives in the **v0.94 overlay**,
   loaded at boot by `mkoverlay.sh v0.94`, after which `startup.sh` runs `rp_power_on -C2`.
   `0x40000000+0x50` is **our own register base**, so `rp_power_on -C2` cannot be run against our
   bitstream — it would scribble on our register bank (0x50/0x60 are `meas_*`) instead of the ADC.

**Consequence — the bring-up sequence is now three steps, in this order** (`scripts/adc_reconfig.sh`):
`mkoverlay.sh v0.94` (restores the SPI master) → `rp_power_on -C2` (configures the ADC) → load our
`.bin` via the FPGA manager. Our bitstream must keep `adc_rst_o = 0` so the config survives; this is
the same handoff RedPitaya themselves rely on when their main bitstream replaces v0.94.

### Known-good reference measurement: the hardware and the loopback are fine (2026-07-19)
Before rebuilding, the fault was isolated by running RedPitaya's **own** v0.94 bitstream (loaded via
the FPGA manager — `mkoverlay.sh` refuses with *"Overlay already exists in the live tree"* once the
boot overlay is applied, so copy `fpga/z20_125_ll/v0.94/fpga.bit.bin` to `/lib/firmware` and load it
exactly like ours), then `rp_power_on -C2`, then their `generate`/`acquire`:

| condition                     | ADC ch1        | ADC ch2        |
|-------------------------------|----------------|----------------|
| generator off                 | noise ±50      | noise ±50      |
| 1.0 Vpp 1 kHz sine, both ch   | clean sine ±15855 | clean sine ±15855 |

**Therefore: the ADC, its SPI configuration, and both loopback cables (DAC1→ADC1, DAC2→ADC2) are
good, and every remaining fault is in our RTL** — which is what WP-ADC-FE fixes. This also anchors
the scale: **1 Vpp ≈ 15855 counts** (LV gain), i.e. full-scale 16-bit signed ≈ 2 Vpp, useful for
WP-CALIB and for sanity-checking `meas_mag` once the lock-in comes alive.
Keep this as the standing go/no-go: if a future bring-up reads zeros, re-run this reference first to
separate "our RTL" from "the hardware".

### Measured: ADC Fs = 62.5000 MS/s, and the returned DCO is 250 MHz (not RedPitaya's declared 125)
Measured on hardware under the known-good RP bitstream: a 100 kHz tone into ADC1, 16384 samples at
decimation 1, gives **625.000 samples/period → Fs = 62.5000 MS/s exactly**. This confirms the
`ADC_FS = 62.5e6` used by the lock-in tuning-word math (`tw_for_hz`) and by INTERFACES §8.

That measurement fixes the whole serial chain by arithmetic:
- 2-wire/16-bit mode ⇒ 2 data lanes per channel ⇒ **8 bits per lane per sample**
- ISERDESE2 in DDR captures 2 bits per DCO period ⇒ 8 bits = **4 DCO periods per sample**
- ⇒ **DCO = 4 × 62.5 MHz = 250 MHz** (period **4.000 ns**), and BUFR ÷4 ⇒ 62.5 MHz parallel clock,
  one sample per parallel cycle (= `adc_dv_o` rate). Frame clock `adc_fclk` = 62.5 MHz (16 ns),
  which matches the constraint our xdc already carried.
- ADDCLKIN = PLL CLKOUT0 = **500 MHz = 8 × Fs**; the ADC divides internally (reg `0x19` FCLK DIV).

**Deviation from the reference, deliberately:** RedPitaya's `Z20_ll_board_red_pitaya.xdc:205` declares
`create_clock -period 8.000 -name adc_dclk [get_ports {adc_dclk_i[1]}]` — 125 MHz, i.e. **2× slow**.
Harmless in their flow (the ISERDES input paths are IDELAY-tuned rather than closed by static timing),
but if we copied it the BUFR-derived parallel domain would be analysed as 31.25 MHz and every
downstream path in the capture domain would receive a 2× slack gift — optimistic constraints that
close in the tool and fail on silicon. **Our xdc declares the DCO at 4.000 ns.**

### Two further Board-A faults found during WP-ADC-FE (2026-07-19)
**(a) We were driving an output pin against the board's oscillator.** The old `board_a.xdc`
constrained `dac_clk_o` — a *forwarded fabric clock output* — onto pin **U18**. On the 65-16, U18
(FPGA-DAC_CLK) is an **input**: it is the 125 MHz board oscillator, declared `dac_clk_i` in
`ref/Z20_ll_board_red_pitaya.xdc:59`. So the PL was driving a push-pull output into a live driver.
This is also the clock the new front-end's PLL needs as its source, and U18 cannot be both — so
`dac_clk_o` is deleted from the top, the BD and the XDC (the DAC is clocked from the fabric, as
before, and nothing is forwarded on that pin). Found by the WP-ADC-FE worker, not by the original
review — it survived every earlier build because an unconstrained-direction conflict is a DRC
warning, not an error.

**(b) The word-clock → fabric handoff was an unsynchronised CDC.** `adc366x_top` drives
`adc_dat_o`/`adc_dv_o` in its internal **BUFR word-clock** domain (62.5 MHz, derived from the ADC's
returned DCO); Board A's fabric runs on **PS FCLK_CLK0** (125 MHz, PS PLL). Those two clocks have
**different sources and are asynchronous** — the "one CDC at the measurement→control handoff" that
INTERFACES §8 already mandates. The first WP-ADC-FE cut passed the raw 16-bit buses straight into
fabric logic, so sample words could tear and the strobe could be sampled metastable. Neither the
implementer nor the adversarial reviewer flagged it (both were focused on fidelity to the vendor
reference, which does not have this split because RedPitaya runs its fabric on the ADC clock).
Fixed by synchronising the *strobe* into the fabric domain and registering the (full-word-stable)
data on the detected edge, plus `set_max_delay -datapath_only` on the bus — the standard
stable-data/synced-strobe handoff, not a bit-wise synchroniser on the bus.

**Process note:** the WP-ADC-FE review brief I wrote asserted that `adc_rst_o = 1` was the safe
value — my own error, written before the hardware investigation. The reviewer contradicted it anyway
and called the polarity fatal, reasoning from the working-silicon reference rather than from my
instruction. Worth keeping: briefs carry the author's stale assumptions, so an authority the
reviewer can check against (here, the vendor top) is worth more than the brief's own claims.

### ROOT CAUSE of `meas_* == 0`: the bitstream does not set the PS clocks (2026-07-19)
**The bug.** `IDELAYCTRL.REFCLK` was wired to `ps_0/FCLK_CLK1` with the block design requesting
`PCW_FPGA1_PERIPHERAL_FREQMHZ {200}`. That request has **no effect at runtime**. On Zynq the PS FCLK
frequencies are established by the **PS boot configuration** (FSBL / device tree); we hot-load our
bitstream into an already-running RedPitaya Linux, so the live rates are whatever RedPitaya's boot
set. Measured (`/sys/kernel/debug/clk/fclk*/clk_rate` on 192.168.8.137):

| clock | measured | our assumption |
|-------|----------|----------------|
| fclk0 | 124999999 (125 MHz) | 125 MHz — correct, hence a working register bank |
| fclk1 | **249999998 (250 MHz)** | we assumed 200 MHz and fed IDELAYCTRL from it |
| fclk2 |  50000000 ( 50 MHz) | — |
| fclk3 | **199999998 (200 MHz)** | what RedPitaya uses: `.REFCLK(fclk[3])`, red_pitaya_top_ll.sv:300 |

**Why it produced exactly this symptom.** 250 MHz is outside IDELAYCTRL's valid REFCLK range, so RDY
never asserts → the IDELAYE2 taps (parameterised `REFCLK_FREQUENCY = 200.0` inside `adc366x_top`)
are never calibrated → the ISERDES samples at the wrong point → the frame lane never presents
`8'hFF`/`8'h00` → the deserializer never qualifies a word → the ping-pong CDC toggle never flips →
`adc_a`/`adc_b` hold their reset value of **exactly 0**, forever. Meanwhile `buffer_write_count`
increments steadily (~20030/s) because the lock-in is faithfully integrating zeros. Every other
hypothesis had checked out — ADC healthy, config persisting, cables good, pipeline running — because
the failure was one clock the design never actually received.
**Fix:** drive `idelay_refclk` from `FCLK_CLK3`. Treat every `PCW_*_FREQMHZ` as documentation only;
the boot config is the authority and the design must MATCH the measured rates.

**Generalisation worth keeping:** a Vivado constraint or BD property describes what the *tool* should
assume, not what the *hardware* will do. `clk_fpga_1` was in the timing database at 5.000 ns while
the silicon ran it at 4.000 ns, and nothing anywhere flagged the discrepancy. Anything the bitstream
does not physically control — PS clock rates, external device configuration, board oscillators —
must be **measured on the target** and the design reconciled to the measurement.

### Four constraints that were silently doing nothing (2026-07-19)
Found by reading the Vivado log rather than trusting `WNS ≥ 0`. All were CRITICAL WARNINGs that did
not fail the build:
1. `set_max_delay ... -to [get_cells ... *u_adc_fe/adc_?_reg[*]]` matched **nothing** — the
   `adc_a`/`adc_b` capture registers are absorbed during optimisation (verified on the routed
   checkpoint: 0 hits for that pattern, while `wc_buf?_reg` matched 64). The measurement CDC data bus
   was therefore **unconstrained** while timing still reported WNS ≥ 0. Fixed by constraining to the
   destination **clock** (`-to [get_clocks clk_fpga_0]`), the robust CDC idiom.
2. `foreach` is **not supported in an .xdc** (Designutils 20-1307) — all 20 serial-lane
   `set_input_delay` constraints were skipped in their entirety. Unrolled explicitly.
3. `set_clock_groups -group [get_clocks ... clk_fpga_0/1]` reported "No clocks matched" during
   synthesis (the BD's PS clocks do not exist that early), so the asynchronous groups have arguably
   **never** applied — including in every earlier build whose timing we accepted.
4. `IOB TRUE` on the ADC serial ports was rejected 14× (Place 30-722): those ports feed
   IDELAYE2/ISERDESE2, not IOB flops. Removed there, kept on the DAC ports.

**Lesson:** `WNS ≥ 0` is only as meaningful as the constraints that were actually applied. Grep the
build log for 12-4739 / 20-1307 / "No clocks matched" and confirm exceptions with `report_exceptions`
before treating a timing number as evidence.

### A second silent clock fault: a BUFG on the 500 MHz ADDCLKIN (2026-07-19)
After the FCLK3 fix, setup and hold both closed (WNS +0.058, WHS +0.028, 0 violated paths) — but
the summary still carried **WPWS −0.155 ns, 1 failing endpoint**, which is easy to skim past because
the two numbers everyone quotes were green. Chasing it found:

```
Clock: pll_adc_dclk (500 MHz ADDCLKIN)   Source: u_adc_fe/i_pll/pll/CLKOUT0
Min Period   BUFG/I   Required 2.155   Actual 2.000   Slack -0.155
Pin: u_adc_fe/i_pll/pll_adc_dclk_BUFG_inst/I   (BUFGCTRL_X0Y18)
```

**Vivado auto-inserts a BUFG on PLL clock outputs**, and had done so on the ADDCLKIN net — despite
the RTL comment on that very wire asserting it went "unbuffered, straight to OBUFDS". A 7-series
BUFG has a minimum period of **2.155 ns (~464 MHz)**; ADDCLKIN is **500 MHz**, so the clock the FPGA
sends the ADC was being pushed through a global buffer ~8% beyond its rated limit. ADDCLKIN is the
one signal without which the ADC cannot serialise anything, and a degraded clock there yields silent
all-zero capture — **indistinguishable at the register level from the IDELAYCTRL fault**, so this is
plausibly a co-cause rather than a footnote. Fixed with `(* CLOCK_BUFFER_TYPE = "NONE" *)` on the
net; the reference drives OBUFDS directly off CLKOUT0 (red_pitaya_top_ll.sv:295).

**Three lessons, all the same shape — the design silently disagreed with its own documentation:**
1. A comment saying a net is unbuffered does not make it so. The tool inserts things. Check the
   implemented design, not the source.
2. **"Timing clean" is not WNS ≥ 0.** WNS and WHS were both positive and green while a clock feeding
   an external device ran past its buffer's rated limit. Read WPWS/TPWS too, and read the *final*
   post-route-phys-opt report — the intermediate `_routed.rpt` still showed 4 violated paths that
   phys_opt had since fixed, so quoting the wrong file would have been wrong in the other direction.
3. Every fault in this front-end has produced the **identical** symptom: `meas_* == 0`. ADC held in
   reset, no ADDCLKIN, missing SPI config, IDELAYCTRL at the wrong frequency, and now an
   over-clocked BUFG — five distinct causes, one indistinguishable observation. That is precisely
   why the §1.1 diagnostic registers were worth a build cycle: without them, each fix is a guess
   validated only by the absence of a symptom that several other bugs also produce.

### 2026-07-20 — Board A PID timing: pipeline stage 3, do NOT multicycle (framework, gated)
The Board A worst intra-fabric path (125 MHz group) is inside the framework PID:
`pid_controller.v` hop `i_increment_s2_reg -> integrator_state_reg` — a 32-bit integrator add
followed by the anti-windup clamp compares + mux (16 logic levels: 13 CARRY4 + LUT2/3/6). It measures
~7.9 ns against the 8.000 ns period and closed only by placement luck across three no-RTL-change builds
(+0.292, -0.066, then phys_opt-dependent). Not a hard failure — a **margin** problem that will bite
once Board B, the spin lane, or the two-board MIMO work adds utilisation. `phys_opt_design` in
`fpga/board_a/create_project.tcl` is the current stopgap, but closing only via physical optimisation
means no real headroom.

- **Multicycle REJECTED (again).** It *looks* like a multicycle candidate — the PID only updates on a
  new measurement (~10-20 kHz) — but `pid_controller.v` launches `i_increment_s2` on `valid_s1` and
  captures `integrator_state` on `valid_s2`, the very next clock. The data genuinely spans one period;
  a `set_multicycle_path` would assert a falsehood and corrupt the integrator on hardware. (Same call
  as the lock-in path — the fix is to pipeline, not to relax the constraint.)
- **Fix: pipeline it** — framework change on `wp/WP-PID-PIPE` (submodule commit 58744d2), the same
  route as `wp/WP-LOCKIN-PIPE`. Splits the old single stage-3 hop into stage 3 (the two adds: the
  integrator add with anti-windup freeze folded in, and the `p_term + old integrator_state` output
  sum) + stage 4 (the clamp/saturate compares + muxes). Each hop is now ~half the depth (an add, or a
  compare-pair + mux, not both in series). Values are bit-identical; `tb_pid_controller`'s per-pulse
  trace is unchanged (converged 1000/1000/999, saturation + anti-windup pass). check_all green
  (codegen in sync, host/regspec pytest, 16/16 sims incl. `tb_lane_closed_loop`).
- **Loop-latency budget.** PID output now lands **4** fabric clocks after `update_pulse` instead of 3
  (+1 x 8 ns = +8 ns). The CoM loop updates once per gate (~10 kSa/s -> one update per >1.25M fabric
  clocks) against a ~100 Hz control bandwidth, so +8 ns is ~1e-6 of the update period — negligible.
  **Not a contract change:** INTERFACES.md pins only the PID register values (`pid_output`,
  `pid_status`), which are unchanged; no section ties the PID pipeline depth. The framework already
  treats PID latency as non-contractual (the earlier 1->3-stage split).
- **Gated — sim only, no Vivado run here.** Hand off for human review + the timing-closure build
  (confirm WNS >= 0, ideally with `phys_opt` *off* to prove the headroom is now real, not luck), then
  the upstream PR to Moore-Lab/red-pitiya-feedback-controller — same as the lock-in pipe PR.
