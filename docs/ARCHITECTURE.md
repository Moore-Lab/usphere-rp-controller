# ARCHITECTURE — `usphere-feedback-controller`

**This is a delta.** Read [`red-pitiya-feedback-controller/docs/ARCHITECTURE.md`](https://github.com/Moore-Lab/red-pitiya-feedback-controller/blob/main/docs/ARCHITECTURE.md)
first for the generic model (N ADC → per-channel DSP → measurement → PID → NCO/DAC → actuator, a
runtime register bank, host `FeedbackController(K)`). This document covers only what is **specific**
to the microsphere instrument: the concrete two-board instantiation, the STEMlab 65-16 TI deltas, the
three control planes and their rates, the data/control-access planes, and the two-repo topology.

---

## 1. Concrete instantiation

Two clock-synchronized STEMlab 65-16 TI boards, 2 ADC / 2 DAC each = 4 channels.

| Axis | Board | ADC in (sensor) | Measurement block | Controller | DAC out → actuator | Regime |
|------|-------|-----------------|-------------------|-----------|--------------------|--------|
| **spin** | **B (master)** | PDB440A (polarization) | `freq_counter` (or PLL) | PID + lock | NCO → EOM driver (optical torque) | fast PL loop, 10s kHz signal, ~100 kHz front-end |
| **z** | **B (master)** | PDB210A | `lock_in` (I/Q) | PID | drive → AOM (IntraAction) | CoM, ~100 Hz, 10 kSa/s loop |
| **x** | **A (slave)** | PDB210A | `lock_in` (I/Q) | PID | drive → piezo tip-tilt (Thorlabs ctrl) | CoM, ~100 Hz, 10 kSa/s loop |
| **y** | **A (slave)** | PDB210A | `lock_in` (I/Q) | PID | drive → piezo tip-tilt (same ctrl) | CoM, ~100 Hz, 10 kSa/s loop |

Board B is master because it carries the already-verified spin loop. x and y share a board because
they drive one physical piezo tip-tilt controller. **Canonical axis order everywhere: `[x, y, z, spin]`.**

---

## 2. STEMlab 65-16 TI deltas (vs the framework's 125-14 baseline)

The reused RTL lane assumes **ADC sample rate == fabric clock == 125 MHz**. On the 65-16 TI that
is no longer true, and the part changes. Bounded, and each fix lands **upstream** in the framework.

- **ADC 62.5 MS/s, fabric & DAC 125 MS/s.** The ADC presents a valid sample every *other* fabric
  cycle. `adc_interface`/capture must honor a **sample-valid strobe at 62.5 MS/s**; `cic_decimator`,
  `comp_fir`, and every frequency constant (NCO tuning words, filter coeffs, `gate_cycles` ≈ 6250 for
  10 kSa/s) re-derive against `f_adc = 62.5 MHz`. **NCO reference on the ADC/demod side runs in the
  62.5 MS/s domain; the output NCO driving the DAC runs at 125 MS/s** — two clock domains, one CDC
  boundary at the measurement→control handoff. Generalization: parameterize the library on
  `ADC_FS` decoupled from `FABRIC_CLK` (→ framework).
- **16-bit ADC** — native 16-bit samples; the framework's `sign_extend_14to16` becomes a pass-through
  / width-select. Lock-in and freq-counter datapaths widen cleanly.
- **Zynq-7020** (`xc7z020clg400-1`) — more LUT/DSP/BRAM headroom than the 7010; new `constraints`.
- **DC-coupled** ADC (DC–30 MHz) — required for the ~100 Hz CoM signals; no AC-coupling workaround.
- **Sync:** S1/S2 daisy connectors carry clock+trigger (Gen 2). `sync_io` retargets from the
  original-gen SATA DAISY pins to S1/S2. Bring-up may use the **X-channel 2.0 Click Shield** (shared
  oscillator, out-of-the-box) rather than direct S1/S2 (possible secondary-board HW mod).

---

## 3. Three control planes

The system runs feedback at three rates. Keeping them separate is the core architectural choice.

**Plane 1 — PL, per board, deterministic (the inner loops).**
- *Spin* (Board B): `freq_counter`/PLL → `pid_controller` → `dac_sine` → EOM. Fast (governed by the
  spin gate, chosen for resolution at 10s-of-kHz — longer gate or PLL, per PLAN). The host only
  *reads* spin frequency; it does not sit in this loop.
- *CoM* (all three axes): `lock_in` demodulates the PDB210A signal against the channel's dither
  reference NCO, gate-accumulates over the ~100 µs window ("oversample the dither"), emits one
  demodulated sample per gate = **10 kSa/s**, which clocks `pid_controller` → drive → AOM/piezo.

**Plane 2 — host, 100 Hz–10 kHz (MIMO coupling), latency-tolerant.**
`rp_optomech.FeedbackController` drains both boards' streams, applies a calibrated **4×4 coupling
matrix K** (Paul-trap cross-axis terms) over `[x, y, z, spin]`, and writes per-axis setpoints back
via the daemon. CoM damping times are seconds, so ~1 ms network round-trips don't bound it. **v1
uses host-side K**; sufficient for static/slow cross-coupling.

**Plane 3 — on-FPGA decoupling, FUTURE (reserved, not built).**
For in-band deterministic cross-talk cancellation, each board applies a fixed-point decoupling matrix
locally at the gate rate using the *other* board's sample, delivered over an inter-board data lane.
The block design **reserves** this: an inter-board serial lane (daisy pairs or E1 GPIO) and a
`decouple` block **instantiated but bypassed** (pass-through). Cross-talk is **characterized at
commissioning**; if it needs in-band cancellation, the upgrade is a wire-up, not a redesign.

---

## 4. Data plane

```
 per board:  lane measurements ─(gate_done, 10 kSa/s)→ streaming_buffer (circular BRAM, FIFO-ordered)
                                                              │ AXI BRAM ctrl (port B)
        host: daemon RB block-read ──→ StreamReader ──→ bulk streamer ──→ same-run HDF5 time-series
                                             │                                (ms-aligned to NI via run_start)
                                             └─ drop handshake: write read_count, read drop_count, log
        host: daemon R (latched regs) ──→ thin scalar poll ──→ HDF5 scalars + GUI
```

- **One record per 10 kSa/s gate, per board** (layout frozen in INTERFACES §3). CoM channel fields
  are `{I, Q, magnitude, drive}`; spin is `{freq, amplitude, drive}`; plus a monotonic `sample_count`
  whose MSB is the multi-board **sync flag**.
- **FIFO that never stalls the writer.** When the host falls behind, the PL overwrites-oldest and
  increments `drop_count`. The host writes `read_count` after each drain; the PL computes fill and
  reconciles. Two independent drop checks: PL `drop_count` (authoritative) + host `sample_count`-gap
  detection. Both logged. (Generalizes `streaming_buffer.v`; `words_per_record` parameterized → framework.)
- **usphere-DAQ**: the 10 kSa/s bulk stream lands as a time-series dataset in the *same run's* HDF5
  as the NI-6363 channels; **ms-level** alignment via a common run-start timestamp, **no** hardware
  sync line to the NI card. Tight/fast synchronized acquisition is future work on a third
  daisy-chained board, not this project.

---

## 5. Control-access plane (human + AI, one surface)

```
PL registers ─ /dev/mem ─ daemon(TCP) ─ BoardSession(2 boards) ─ usphere_fpga Layer-2 driver
                                                                     │  (drivers/schema.py)
                                                 ┌───────────────────┴───────────────────┐
                                            proprioception (Commanded/Measured/Inferred)  │
                                                 │                                        │
                                        SIMPLE-AI control panel (human)         AI decision-maker
```

The instrument is exposed as **one SIMPLE-AI Layer-2 driver** (`drivers/usphere_fpga/`, mirroring
`edwards_tic/`) that wraps both `BoardSession`s and presents the four axes as a single device. Its
schema declares every control (setpoints, gains, enables, lock engage/disengage, dither) and every
status field (per-axis frequency/I/Q/magnitude/drive/lock/saturation) in canonical SI units. Because
the panel and docs are schema-generated, the **human GUI comes for free**, and the **AI** reads the
same declared surface — satisfying "controls easily accessible by a human or an AI." Measured fields
feed proprioception; there is no control reachable only by raw register edits.

---

## 6. Two-repo topology

```
usphere-feedback-controller/           (NEW — this repo, microsphere-specific)
  regspec/specs/                        board_a.yaml, board_b.yaml (consume the framework generator)
  fpga/board_a/  fpga/board_b/          structural top + block-design Tcl + constraints per board
  host/                                 stream drain, bulk HDF5 streamer, MIMO K loop, calibration
  calibration/                          EOM torque-vs-V, AOM V-vs-z, piezo V-vs-x/y runbooks + scripts
  docs/ roles/ CLAUDE.md                (this workspace)

red-pitiya-feedback-controller/        (FRAMEWORK — consumed; changes are GATED + orchestrator-owned)
  rtl/…                                 reused as-is; upstream-bound additions land here:
                                          · ADC_FS≠FABRIC_CLK parameterization (dsp/io)
                                          · streaming_buffer drop-detection + words_per_record
                                          · sync_io S1/S2 Gen-2 retarget
                                          · decouple.v stub (bypassed) for the future MIMO plane
  regspec/, host/rp_optomech/           reused; generator gains an adc_fs knob (upstream)

SIMPLE-AI/                             (CONSUMED)
  drivers/usphere_fpga/                 the Layer-2 driver lives here (one-driver-per-instrument)
```

**Bidirectional flow.** Workers *consume* framework modules. Any output that is not
microsphere-specific — the 62.5 MS/s parameterization, the FIFO/drop generalization, the Gen-2 sync
retarget, the decoupling stub — is **contributed upstream to the framework** as part of that work
package's definition-of-done, with the framework's CI green, and mirrored per its "keep the two in
step" rule. Framework changes are a **gate** (they affect every downstream experiment) and are
orchestrator-owned. Exclusive path ownership therefore spans **both** repos (see INTERFACES §7).

---

## 7. Key rationale

- **Spin on the PL, not in the host loop** — MHz-class bandwidth and noise sensitivity; the host
  can't close it. The host reads spin frequency as a measurement only.
- **CoM at 10 kSa/s** — 100× the ~100 Hz resonance; ample phase margin for cold-damping/PID, and a
  natural stream rate. The lock-in gate *is* the "oversample the dither" step.
- **Host-side MIMO first, on-FPGA reserved** — the host K path is how you *measure* the coupling in
  the first place and suffices for static/slow terms; committing to on-FPGA before the coupling is
  characterized would over-build. Reserving the hooks keeps the upgrade cheap.
- **FIFO that never stalls the writer** — back-pressure into a real-time control loop is dangerous;
  overwrite-oldest + explicit `drop_count` keeps the loop safe while making loss observable.
- **Per-board records** — each board owns its 2 channels; the host aligns via the shared gate/sync
  flag. Keeps the two boards independent and matches the reused streaming model.
- **Reuse over reinvention** — the DSP lane, lock-in, sync, streaming core, codegen, and host package
  are bench/sim-verified; this project instantiates and extends them, and pays generalizations back.
