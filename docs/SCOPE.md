# SCOPE — `usphere-feedback-controller`
### Two-board Red Pitaya (STEMlab 65-16 TI) 4-channel CoM + spin feedback controller

**Status:** Phase 0, presented for **GATE 0 sign-off**. Frozen only after sign-off.
**Brief author:** Lucas Darroch (Moore Group, Yale). **Prepared by:** bootstrap session.
**Replaces:** the NI PXIe-7856R FPGA controller on the silica microsphere setup.

---

## 0. Framing — this builds on an existing framework (not greenfield)

The heavy machinery already exists, bench- and sim-verified, and is **reused, not rebuilt**:

- `red-pitiya-spin-controller` — the working, hardware-verified single-board instrument
  (DSP lane ADC→CIC→FIR→measurement→PID→NCO→DAC, fixed-point PID, lock acquisition, streaming
  buffer, two-board gate sync measured on hardware). The **spin channel already works.**
- `red-pitiya-feedback-controller` — the reusable framework extracted from it: a register-spec
  **codegen** (one YAML → AXI Verilog + host Python + docs), an `rtl/` library, a built+tested
  **`lock_in` (I/Q)** measurement block for displacement/CoM, `sync_io` (multi-board sync), the
  `rp_optomech` host package (`BoardSession`, `StreamReader`, `FeedbackController(K)`), and a
  3-axis CoM **skeleton** (`examples/nanosphere`).

**`usphere-feedback-controller` is a new, microsphere-specific repo that consumes the framework.**
Development is **bidirectional**: workers consume framework modules, and any *generalizable* output
produced here (see §4) is **contributed back upstream** to the framework as part of that work
package's definition-of-done. Framework changes are gated; the orchestrator owns framework shared files.

---

## 1. Objective

Replace the NI FPGA with **two clock-synchronized Red Pitaya STEMlab 65-16 TI boards** running a
**4-channel real-time feedback loop** on an optically levitated **silica microsphere**:

- **3 CoM axes (x, y, z)** — resonances ~100 Hz. Sensed by Thorlabs **PDB210A** balanced
  photodiodes via **lock-in** demodulation. Actuated by **z**→AOM (IntraAction), **x/y**→piezo
  tip-tilt mirror (Thorlabs piezo controller). CoM feedback runs on a **10 kSa/s main loop**
  (ADC oversampled/demodulated to 10 kSa/s).
- **1 spin axis** — sphere rotation up to 10s of kHz, sensed by a **PDB440A** (front-end amplifier
  designed to ~100 kHz, sampled far above Nyquist). Actuated by an **EOM** (optical torque). Runs
  as a **fast PL loop**; the host reads it as a measurement.

All actuators take a control voltage for linear control (Red Pitaya DAC, ±1 V @ 50 Ω). The 10 kSa/s
per-channel stream feeds a **FIFO** the host drains with **explicit dropped-data accounting**,
coordinates with `usphere-DAQ` (HDF5), and every control is uniformly accessible to a **human or an
AI** through a `SIMPLE-AI` Layer-2 driver.

---

## 2. Hardware — STEMlab 65-16 TI (implications)

A good fit, with bounded porting work from the framework's 125-14 baseline.

**Fits:** 16-bit ADC (**DC-coupled**, DC–30 MHz) — good for ~100 Hz CoM signals and a resolution
win; **Zynq-7020** (more logic/DSP/BRAM than the 7010) — headroom for 4 ch + FIFO + future
inter-board logic; **S1/S2 daisy connectors carry clock *and* trigger** (Gen 2, ~500 Mb/s
differential pairs) — a coherent two-board system is possible, and those pairs (or the 22 E1 GPIOs)
can later carry inter-board *data*.

**Porting work (bounded; both become upstream contributions):**
1. **62.5 MS/s ADC while fabric/DAC run at 125 MS/s.** Framework RTL assumes ADC = fabric rate. The
   ADC delivers a valid sample every *other* fabric cycle; all frequency-domain constants
   (decimation, NCO words, filter coeffs, `gate_cycles` ≈ 6250 for 10 kSa/s) re-derive. →
   generalize the library on `adc_fs ≠ fabric_clk`.
2. **Zynq-7010→7020 + SATA-DAISY→S1/S2 Gen-2 sync.** New constraints (`xc7z020`, S1/S2 pins) and a
   different sync mechanism. **Bring-up caveat:** the **X-channel 2.0 Click Shield** sync path works
   out-of-the-box; driving S1/S2 directly may need a hardware mod on the secondary board — so the
   two-board sync bring-up depends on whether the Click Shield is used (affects the hardware gate).

---

## 3. Scope

### In scope
1. **Register spec(s)** for the 2-board design (reuse codegen): a spin `freq_counter` lane + CoM
   `lock_in` lanes, split per §4.
2. **62.5 MS/s re-parameterization** of the reused DSP lane + **10 kSa/s gate timing**.
3. **FIFO + drop-detection** (extend `streaming_buffer.v`): per-board circular BRAM, FIFO-ordered
   for the host, **writer never stalls** (overwrite-oldest + `drop_count`); host-writable
   `read_count` register + per-record `sample_count`. Record layout per §4.
4. **Per-board block designs** (freq-counter lane + lock-in lanes + FIFO + sync + a reserved
   inter-board data lane + a bypassed MIMO/decoupling slot), via the framework generator or adapted
   from the spin repo's known-good Tcl. *(Vivado + board — gated.)*
5. **Two-board clock+trigger sync bring-up** on the real pair. *(Hardware — gated.)*
6. **Host loop**: `FeedbackController` with a real **host-side coupling matrix K**, the 10 kSa/s
   drain, and the drop-detection handshake. Reuses `rp_optomech`.
7. **usphere-DAQ integration**: a bulk streamer (block-read drain → HDF5 time-series in the same run)
   + a thin scalar poll for the GUI, replacing the NI `daq_fpga.py` path.
8. **SIMPLE-AI integration**: a Layer-2 driver (`drivers/schema.py`) exposing every control; state
   into proprioception (Commanded/Measured/Inferred).
9. **Actuator calibration** runbooks/scripts: EOM torque-vs-V, AOM V-vs-z, piezo V-vs-x/y.
10. **Design-for-future** (no build now): reserve the inter-board data link + the bypassed on-FPGA
    decoupling block so a cross-talk-cancellation upgrade is a wire-up, not a redesign.

### Out of scope
- Reinventing the framework core (RTL library, codegen, `lock_in`, `sync_io`, streaming core,
  `rp_optomech`) — consumed as-is; shared-module changes mirrored upstream (§4), gated.
- The spin controller's PL algorithm — reused unchanged.
- Optical-bench / front-end analog electronics (photodiode wiring, anti-alias LPF, the 100 kHz spin
  amplifier). *(Constraint that binds us: DC-coupled front end for CoM — satisfied by the 65-16 TI.)*
- SIMPLE-AI's higher layers (skills, plans, autonomy policy) — this exposes the driver + proprioception surface only.
- **On-FPGA cross-talk cancellation** and **tight RP↔RP synchronized fast acquisition** — *designed
  for* (reserved hooks) but not built now; the latter is a future third daisy-chained board.

---

## 4. Decisions locked at GATE 0

| # | Decision |
|---|----------|
| Board | 2× **STEMlab 65-16 TI** (Gen 2, 16-bit/62.5 MS/s ADC, 14-bit/125 MS/s DAC, Zynq-7020, DC-coupled). |
| Repo | New **`usphere-feedback-controller`** consuming `red-pitiya-feedback-controller`; **bidirectional** — generalizable outputs contributed upstream as part of DoD; framework changes gated. |
| Channel↔board | **Board B = master**: z (AOM) + spin (EOM). **Board A = slave**: x + y (piezo tip-tilt). 2 in / 2 out per board. |
| Coupling (v1) | **Host-side** K matrix in `FeedbackController`; per-axis inner loops on the PL; boards share **clock + trigger** only. Sufficient for static/slow cross-coupling. |
| Coupling (future) | **Reserve** an inter-board data lane (daisy pairs / E1 GPIO) + a fixed-point decoupling block **instantiated-but-bypassed**. Cross-talk **characterized at commissioning**; FPGA modified then if in-band deterministic cancellation is needed. |
| Spin | Fast **PL loop**, read by host as a measurement. Plan will choose **gate length / optional digital PLL** (few rotation cycles per 100 µs gate at 10s-of-kHz → counting loses resolution). |
| Buffer | Per-board circular BRAM, **FIFO-ordered for host, writer never stalls** (overwrite-oldest + `drop_count`). |
| Drop detection | PL keeps `write_count` + per-record `sample_count`; host writes back **`read_count`**; PL computes fill, overwrites-oldest, bumps `drop_count`; host cross-checks via `sample_count` gaps. Both logged. |
| Record (per gate, per board) | Per CoM channel: **{I, Q, magnitude, DAC drive}**; spin: {freq, amplitude, DAC drive}; + `sample_count` + sync flag. |
| DAQ / timing | Bulk stream → **same-run HDF5** time-series dataset + thin scalar poll for GUI. **ms-level** alignment to the NI-6363 via common run-start time; **no** hardware sync line to the NI card. |
| Integration | **SIMPLE-AI Layer-2 driver** (`drivers/schema.py`) + proprioception → one surface for human + AI. |

---

## 5. Success criteria (measurable)

1. **All four axes closed-loop simultaneously**, across two clock-synced 65-16 TI boards, CoM loops at 10 kSa/s.
2. **Zero undetected drops**: in an induced-overrun stress test, `drop_count` equals the overwritten-record count; steady state logs zero. Data lands in the same-run HDF5, index-aligned across boards (sync flag on 100 % of slave records).
3. **Uniform human/AI control**: through the SIMPLE-AI schema, both the control panel and a programmatic AI caller read all measured + commanded state and set every control (setpoints, gains, enables, lock engage). No control reachable only by raw register edits.
4. **Regression vs single-axis**: per-axis position RMS with all loops closed within a target factor (set in PLAN) of single-axis-only; measured cross-coupling matrix reported after lock.
5. **Spin lock preserved** (already verified) **+ CoM stabilization demonstrated** on the silica microsphere.
6. **Upstream hygiene**: the generalizable outputs (62.5 MS/s parameterization, FIFO/drop block, Gen-2 sync port, decoupling-block stub) are merged into the framework with its CI green.

*Feasibility margins:* 10 kSa/s × ~6 words × 4 B ≈ 240 kB/s/board — trivial for the daemon's bulk
block-read + Ethernet; a 4096-record FIFO ≈ 0.4 s buffer, 100 ms polling drains ~1000 records (ample);
10 kHz loop vs 100 Hz resonance = 100× oversampling (ample phase margin); Zynq-7020 BRAM/DSP easily holds it.

---

## 6. Key risks and retirement

| Risk | Retirement |
|------|-----------|
| 62.5 MS/s ADC ≠ fabric rate breaks a reused-RTL assumption | Re-parameterize the lane early as a standalone WP with a loopback sim check *before* the block design; land it upstream. |
| Gen-2 sync bring-up differs from the verified SATA path (Click Shield vs direct S1/S2 + possible HW mod) | Make two-board sync its own hardware gate; confirm Click-Shield availability; fall back to the shield if direct S1/S2 needs a mod. |
| CoM error-signal source / dither (the spin repo's own open question) | Specify the lock-in reference (= dither drive) in INTERFACES; bring-up step verifies lock-in magnitude peaks on-band **before** closing any loop (mirrors `tb_lock_in` on silicon). |
| Spin frequency resolution at 10s-of-kHz with short gates | Plan selects gate length or the optional digital PLL; validate against a known tone in loopback. |
| Two-repo drift (specialized vs framework) | Single-writer discipline + gated framework changes + a mirror step in DoD; exclusive owned paths across both repos. |
| FIFO overrun losing data silently | `drop_count` + host `read_count` handshake; success criterion #2 stress-tests it. |
| Actuating a real trapped sphere is destructive if wrong | Any actuation on a levitated particle (EOM/AOM/piezo) is a **gate the first time per axis**. |

---

## 7. External dependencies
- **Hardware:** 2× STEMlab 65-16 TI (+ two-board sync: X-channel 2.0 Click Shield *or* S1/S2 cabling);
  PDB210A ×3, PDB440A; AOM (IntraAction) + driver; piezo tip-tilt + Thorlabs piezo controller;
  EOM + driver (model TBD, linear-V input); the ~100 kHz spin front-end amplifier (in development).
- **Toolchain:** Vivado ML 2025.2.1 with **Zynq-7020** device files; Icarus Verilog; Python 3
  (+PyYAML, numpy, pytest) on the dev host; stdlib Python on the boards. *(Vivado + boards live only
  on the device-connected machine.)*
- **Repos:** `red-pitiya-feedback-controller`, `red-pitiya-spin-controller`, `usphere-DAQ`, `SIMPLE-AI`.

---

## 8. Human gates
- **GATE 0 — scope sign-off** *(this document)*.
- **GATE 1 — plan + interface freeze**: the register spec(s), the FIFO/drop contract, the record
  layout, the DAQ streamer contract, and the SIMPLE-AI driver schema frozen before parallel work.
- **Execution gates**: each Vivado bitstream build (WNS ≥ 0, `-jobs 1`); firmware load; two-board sync
  bring-up; **first closed loop on real optics, per axis**; coupling-matrix calibration (perturbing a
  real trapped sphere); any upstream framework merge.

---

## 9. Right-sizing (Principle 6)
The framework carries the machinery, so this workspace is lighter than canonical. `ARCHITECTURE.md`
will be a short **delta** over the framework's (no restating). PLAN work packages skew to *spec +
62.5 MS/s port + block-design + host + integration + calibration* over new RTL. `INTERFACES.md` is
small and high-value: the register spec, the FIFO/drop + record contract, the DAQ streamer signature,
and the SIMPLE-AI driver schema. Two-repo ownership (specialized + framework shared files) is called
out explicitly in the role prompts.
