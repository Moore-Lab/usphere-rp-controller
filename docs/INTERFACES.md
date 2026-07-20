# INTERFACES — `usphere-feedback-controller` (FROZEN at GATE 1)

> **Re-frozen 2026-07-18** with three intent-preserving clarifications (no generated code changed):
> `gate_cycles_*` count **ADC samples**, not fabric cycles; §7 folds `rtl/measurement/{lock_in,freq_counter}.v`
> under WP-ADCFS; CoM lanes are authored as flat axis-letter register lists. Rationale in `DECISIONS.md`.

These are the contracts parallel workers build against. **Changing any of them is a gate**, not a
unilateral edit — if a contract is wrong, stop and escalate. Reused contracts live in the framework
and are referenced, not restated:
[`regspec/SCHEMA.md`](https://github.com/Moore-Lab/red-pitiya-feedback-controller/blob/main/regspec/SCHEMA.md)
(YAML spec format), [`rtl/measurement/INTERFACE.md`](https://github.com/Moore-Lab/red-pitiya-feedback-controller/blob/main/rtl/measurement/INTERFACE.md)
(measurement block), [`docs/INTERFACES.md`](https://github.com/Moore-Lab/red-pitiya-feedback-controller/blob/main/docs/INTERFACES.md)
(register-port naming: generated `<reg>_o` = PL inputs from the bank, `<reg>_i` = PL status into the bank).

Global conventions (§8) apply throughout. **Axis order everywhere: `[x, y, z, spin]`.**

---

## §1 Register spec (AXI4-Lite, generated from YAML)

Two specs — `regspec/specs/board_a.yaml` (x, y) and `board_b.yaml` (z, spin) — drive the codegen
(`gen_all.py` → `<board>_regs.v` + `registers_<board>.py` + docs). **The spec is the contract; the
generator auto-allocates offsets** and a `verify_offsets`-style check enforces them. Register
*names, access, fields, and semantics* below are frozen; byte offsets are generated.

**Shared header (both boards)**

| Register | Acc | Fields / meaning |
|----------|-----|------------------|
| `control` | rw | `sys_enable[0]`, `dac_enable[1]`, `phase_reset[2]`; per-CoM-axis `pid_enable`, and (Board B) spin `pid_enable`/`lock_enable` bits |
| `magic` | ro | const `0xDEADBEEF` (bridge sanity) |
| `scratch` | rw | SW round-trip test |
| `gate_cycles_com` | rw | lock-in window in **ADC samples** (6250 → 10 kSa/s at 62.5 MS/s ADC). Post-WP-ADCFS the gate counts ADC valid-strobes, not fabric cycles. |
| `gate_cycles_spin` | rw | *(Board B)* spin measurement window in **ADC samples** (set for resolution at 10s kHz) |
| `threshold` | rw | discriminator / sensitivity (codes) |
| `sync_control` | rw | `master_en[0]`, `slave_en[1]`, `retransmit_en[2]` (drives `sync_io`) |

**Streaming buffer + drop detection (both boards)** — see §3 for semantics.

| Register | Acc | Meaning |
|----------|-----|---------|
| `buffer_enable` | rw | `enable[0]` — stream one record per gate |
| `buffer_write_ptr` | ro | next slot the PL will write |
| `buffer_write_count` | ro | monotonic total records written |
| `buffer_read_count` | **rw** | **host writes** the total it has consumed |
| `buffer_drop_count` | ro | records overwritten before the host read them |
| `buffer_depth` | ro | const, records |
| `buffer_words_per_record` | ro | const (7 for A, 6 for B) |

**Reserved for the future on-FPGA decoupling plane (both boards)** — present, inert in v1.

| Register | Acc | Meaning |
|----------|-----|---------|
| `interboard_control` | rw | reserved; default 0 (inter-board data lane disabled) |
| `decouple_bypass` | rw | reset **1** = pass-through (decoupling block bypassed) |
| `decouple_coeff[..]` | rw | reserved fixed-point cross-axis coefficients |

**Per-channel lane — `lock_in` (CoM: x,y on A; z on B).** The lane register set below, replicated per
axis (`{name}_{axis}`, frozen axis letters). *Authoring note (2026-07-18): the framework codegen's
`channels:` expansion substitutes a numeric suffix (`_0/_1`), so the specs author these lanes as flat
per-axis register lists to preserve the frozen axis-letter names (`_x/_y/_z`).*

| Register | Acc | Meaning |
|----------|-----|---------|
| `lockin_ref_tw` | rw | dither/reference NCO phase increment (the demod frequency) |
| `drive_amplitude` | rw | feedback (and dither, if applied) drive amplitude scale |
| `pid_setpoint` | rw | target for the demodulated error (signed; 0 = cool to zero) |
| `pid_gains` | rw | `[31:16]=kp`, `[15:0]=ki` (Q4.12 signed) |
| `nco_shift` | rw | PID-out shift before the drive |
| `pid_output` | ro | control output |
| `pid_status` | ro | `sat_high[0]`, `sat_low[1]` |
| `meas_i`, `meas_q` | ro | demodulated I, Q |
| `meas_mag` | ro | magnitude over the gate |

**Per-channel lane — `freq_counter` (spin on B).**

| Register | Acc | Meaning |
|----------|-----|---------|
| `nco_tuning_word` | rw | EOM-drive NCO increment |
| `nco_amplitude` | rw | EOM-drive NCO amplitude |
| `freq_count_dec` | ro | decimated cycle count (∝ f_rot) |
| `amp_dec` | ro | decimated amplitude |
| `pid_setpoint`, `pid_gains`, `nco_shift`, `pid_output`, `pid_status` | rw/ro | as above |
| `lock_status` | ro | `locked[0]` |
| `lock_target_tw`, `lock_ramp_rate`, `lock_capture_win` | rw | lock-acquisition ramp params |

<!-- ===================== BEGIN: PENDING SIGN-OFF ===================== -->
### §1.1 Bring-up diagnostics — Board A (**PENDING SIGN-OFF, NOT FROZEN**)

> **Status: this subsection is a contract EXTENSION, not part of the GATE 1 freeze.** It was added
> (WP-ADC-DEBUG, branch `wp/WP-ADC-DEBUG`) to unblock hardware bring-up of the Board A ADC receive
> path. **It requires the human's sign-off before it is considered frozen.** Everything above this
> block is unchanged frozen contract text.
>
> **What it does and does not do.** It adds **four read-only registers at previously-unused offsets
> (`0x94`–`0xa0`)** on Board A only. It **moves nothing**: no existing register changes offset, name,
> access, reset, or field layout (`0x3c`/`0x40` were already `decouple_coeff_0/1`, so the block
> starts after `meas_mag_y` @`0x90`). No register here is written by software or read by the PL
> datapath — it is **observation only**, deliberately incapable of perturbing what it observes.

**Why.** On hardware (192.168.8.137) the measurement pipeline demonstrably **runs** —
`buffer_write_count` increments steadily with `buffer_enable=1` — while `meas_i_x`/`meas_q_x`/
`meas_mag_x`/`meas_mag_y` read **exactly 0** at every drive amplitude. The ADC itself is healthy and
its SPI configuration survives our bitstream. `adc_a`/`adc_b` are fabric-domain registers that update
only on a toggle edge from the word-clock domain, and that toggle flips only when `adc366x_top`
qualifies a word. If the PLL never locks, IDELAYCTRL never becomes ready, `adc_en` never asserts, or
the frame lane never aligns, no transfer ever occurs and `adc_a`/`adc_b` hold their reset value of
exactly 0 forever — precisely the symptom. These registers identify **which**.

| Offset | Register | Acc | Meaning |
|--------|----------|-----|---------|
| `0x94` | `adc_debug_status` | ro | `pll_locked[0]`, `idelay_ready[1]` (IDELAYCTRL RDY), `adc_en[2]` (enable-sequencer output), `adc_dv_level[3]` (`adc366x_top.adc_dv_o` level = frame aligned), `toggle_sync[4]` (fabric-domain CDC toggle state) |
| `0x98` | `adc_valid_count` | ro | free-running 32-bit count of `adc_valid` pulses in the **fabric** domain |
| `0x9c` | `adc_raw_sample` | ro | `{adc_b[15:0], adc_a[15:0]}` — most recent captured sample pair |
| `0xa0` | `adc_frame_debug` | ro | `adc_a_or[15:0]`, `bitslip_cnt[18:16]`, `adc_a_changed[19]`, `bitslip_churn[27:20]`, `dv_rise_count[31:28]` |

**Reading `adc_valid_count` (`0x98`) — the single most valuable number.**
`0` after seconds of running ⇒ the deserializer has **never** handed a word across the CDC; the fault
is at or above the front-end. Incrementing at ~62.5e6/s ⇒ the front-end is alive and the fault is
downstream of the CDC.

**Reading `adc_frame_debug` (`0xa0`) — what it does and does not tell us.**
The three files in `fpga/board_a/rp_adc/` are **vendored verbatim and stay byte-identical**, so
`adc366x_top` was *not* modified to add debug outputs. Everything here is derived from outside it,
using the ports it already exposes (`cfg_bslip_o`, `adc_dv_o`) plus the captured samples:

- `bitslip_cnt[18:16]` — the synchronised `cfg_bslip_o`, i.e. `adc366x_top`'s barrel-shift search
  position. **Caveat:** this is a 3-bit bus crossing clock domains without a handshake, so a read
  taken mid-increment can show a torn value. It is meaningful for *activity*, not for its exact
  instantaneous value.
- `bitslip_churn[27:20]` — saturating count of observed `bitslip_cnt` changes. `adc366x_top`
  increments `slip_cnt` whenever the frame lane fails the `8'hFF`/`8'h00` test, so: **churning** =
  the search is running but never settling (frame present, alignment failing); **frozen with
  `adc_dv_level`=1** = aligned and stable; **frozen at 0 with `adc_dv_level`=0** = the word clock
  itself is not running (no returned DCO / BUFR dead). This last case is the key discriminator.
- `dv_rise_count[31:28]` — saturating count of `adc_dv_o` **rising edges**. `adc_dv_o` is a *level*,
  not a per-sample pulse, so this counts alignment-**acquisition** events, not samples.
- `adc_a_or[15:0]` — sticky bitwise-OR over every captured `adc_a`. Non-zero proves at least one bit
  of channel A has been seen high at least once.
- `adc_a_changed[19]` — sticky; set when a captured `adc_a` differs from the first one captured.
  `adc_a_or` alone **cannot** distinguish constant from varying (a stuck `0xFFFF` ORs to `0xFFFF`
  forever); this bit is what separates "constant" from "varying".

**What it cannot tell us.** Without touching the vendor file there is no tap on the raw frame-lane
byte itself, on the per-lane IDELAY tap values, or on `bitslip_val` as a per-sample qualifier. If the
above proves insufficient to localise the fault, adding a real frame tap would require modifying
`adc366x_top.sv`, which is a **gate** (it breaks the verbatim-vendoring guarantee) and must be
decided by the human, not done implicitly.

**Unrelated finding recorded here for the record (NOT addressed by this change).** With
`gate_cycles_com = 6250` at 62.5 MS/s the record rate should be ~10 000/s; the measured rate is
~20 030/s, i.e. **2×**. That is consistent with the gate counting 125 MHz fabric cycles rather than
ADC valid-strobes, which would contradict the `gate_cycles_com` semantics in the shared-header table
above ("counts ADC valid-strobes, not fabric cycles"). `STROBE_DIV` and the gate were deliberately
**left untouched** by WP-ADC-DEBUG. This needs its own work package.
<!-- ====================== END: PENDING SIGN-OFF ====================== -->

---

## §2 Measurement-block contract

Unchanged from the framework's frozen
[`rtl/measurement/INTERFACE.md`](https://github.com/Moore-Lab/red-pitiya-feedback-controller/blob/main/rtl/measurement/INTERFACE.md):
`(clk, rst_n, adc_sample, gate_cycles, threshold, …) → (error_count[31:0], amplitude[15:0], gate_done)`.
`gate_done` clocks the PID, lock, and buffer write.

- **CoM axes → `lock_in`**: block-specific config is `lockin_ref_tw`. It I/Q-mixes `adc_sample`
  against the reference NCO and gate-accumulates → `error_count` carries the demodulated quadrature
  the PID drives to `pid_setpoint`; `amplitude` = magnitude. **The "dither" is this reference NCO**;
  if a physical dither is applied, the same word sets the drive tone via `drive_amplitude`.
- **Spin → `freq_counter`**: `error_count` = Schmitt zero-crossing count over the gate (∝ f_rot).
- **62.5 MS/s note**: `adc_sample` arrives with a valid strobe at 62.5 MS/s while `clk`=125 MHz; the
  block and its decimation consume the strobe, not every cycle (framework parameterization, WP-ADCFS).
- Multi-board: blocks accept `sync_reset`/`sync_slave_mode` so Board B's gate governs Board A.

---

## §3 Streaming record + FIFO/drop contract (NEW — frozen)

One record per `gate_done` (10 kSa/s), per board, into the circular BRAM. Little-endian; 16-bit
sub-fields pack low/high in a 32-bit word. **`sample_count` MSB is the sync flag** (set on the first
record after a `sync_reset`; counts are far below 2³¹).

**Board A record — `words_per_record = 7` (28 bytes)**

| Byte | Field | Type |
|------|-------|------|
| 0x00 | `x_i` | int32 |
| 0x04 | `x_q` | int32 |
| 0x08 / 0x0A | `x_mag` / `x_drive` | uint16 / int16 |
| 0x0C | `y_i` | int32 |
| 0x10 | `y_q` | int32 |
| 0x14 / 0x16 | `y_mag` / `y_drive` | uint16 / int16 |
| 0x18 | `sample_count` | uint32 (bit31 = `sync_flag`) |

**Board B record — `words_per_record = 6` (24 bytes)**

| Byte | Field | Type |
|------|-------|------|
| 0x00 | `z_i` | int32 |
| 0x04 | `z_q` | int32 |
| 0x08 / 0x0A | `z_mag` / `z_drive` | uint16 / int16 |
| 0x0C | `spin_freq` | uint32 |
| 0x10 / 0x12 | `spin_amp` / `spin_drive` | uint16 / int16 |
| 0x14 | `sample_count` | uint32 (bit31 = `sync_flag`) |

*(If the built `lock_in` I/Q width exceeds int32, that is a spec-WP finding raised at freeze — the
field widths above are the contract to confirm against the block, not to guess past.)*

**FIFO semantics (writer never stalls).** The PL writes every gate. When
`write_count − read_count == depth`, the next write **overwrites the oldest** record and increments
`drop_count`. `read_count` is **host-written** after each drain. Two independent drop signals: PL
`drop_count` (authoritative) and host-side `sample_count`-gap detection. Both logged. Generalizes
`streaming_buffer.v` with a parameterized `words_per_record` (WP-FIFO → framework).

---

## §4 Host API contract (`rp_optomech`)

- **Daemon protocol** (reused, unchanged): `R <off>` / `W <off> <val>` for registers, `RB <off>
  <count>` for bulk BRAM reads.
- **`StreamReader` record dtypes** (frozen; must match §3 exactly):
  ```python
  DT_BOARD_A = np.dtype([('x_i','<i4'),('x_q','<i4'),('x_mag','<u2'),('x_drive','<i2'),
                         ('y_i','<i4'),('y_q','<i4'),('y_mag','<u2'),('y_drive','<i2'),
                         ('sample_count','<u4')])
  DT_BOARD_B = np.dtype([('z_i','<i4'),('z_q','<i4'),('z_mag','<u2'),('z_drive','<i2'),
                         ('spin_freq','<u4'),('spin_amp','<u2'),('spin_drive','<i2'),
                         ('sample_count','<u4')])
  ```
- **Drop handshake** (frozen call shape): after `recs = reader.drain(board)`, host calls
  `board.write_reg('buffer_read_count', reader.consumed)` and reads `buffer_drop_count`; a jump in
  `recs['sample_count'] & 0x7FFFFFFF` beyond the expected stride is logged as a host-detected gap.
- **`FeedbackController(K)`**: `K` is a **4×4** matrix over `[x, y, z, spin]`; input is the per-axis
  measurement vector (CoM error from `meas_*`, spin from `freq_count_dec`), output is per-axis
  setpoint writes to each board's `pid_setpoint_<axis>`. Axis ordering is frozen. v1 ships `K`
  diagonal + calibrated off-diagonal from WP-CALIB.

---

## §5 usphere-DAQ contract

Two paths into the **same run's HDF5**:

- **Bulk streamer** (`host/hdf5_streamer.py`): drains each board via daemon `RB`, appends to a
  chunked time-series dataset per board — `/beads/rp_stream/board_a` (dtype `DT_BOARD_A`),
  `/beads/rp_stream/board_b` (dtype `DT_BOARD_B`). Dataset attrs: `run_start_unix` (float, for
  **ms-level** alignment to the NI-6363 channels), `gate_hz`, `board_id`, `sample_count_start`. No
  hardware sync line to the NI card.
- **Thin scalar poll** (a `usphere-DAQ` plugin, existing protocol): module exposes
  `MODULE_NAME = "RP_FEEDBACK"`, `DEVICE_NAME`, `CONFIG_FIELDS`, `DEFAULTS`, `read(config) -> dict`,
  `test(config) -> (bool, str)`. `read` returns current scalars for the GUI/log:
  `{spin_freq_hz, x_mag, y_mag, z_mag, x_locked, y_locked, z_locked, spin_locked, drop_count_a,
  drop_count_b}`. Unreadable registers store `0.0` (per the existing plugin convention).

---

## §6 SIMPLE-AI Layer-2 driver schema

Package `SIMPLE-AI/drivers/usphere_fpga/` mirrors `edwards_tic/`
(`__init__.py`, `driver.py`, `schema.py`, `transport.py`, `exceptions.py`), exporting
`USPHERE_FPGA_SCHEMA` and `USphereFPGADriver`. The driver wraps **both** `BoardSession`s and presents
the four axes as one device. Conforms to `drivers/schema.py` (`Kind`, `Unit`, `Range`, `Parameter`,
`StatusField`, `DriverSchema`). **All values canonical SI**, converted inside the driver; public
methods keyword-only after the first positional; `read_*` always hit the device (caching is
proprioception's job).

**Axis parameter**: `Kind.ENUM`, `choices = ("x","y","z","spin")`.

**Actions (Commanded)**
| Method | Params (SI) |
|--------|-------------|
| `set_setpoint(axis, *, value)` | value: FLOAT — CoM error target (V) or spin frequency (Hz) |
| `set_gains(axis, *, kp, ki)` | FLOAT, FLOAT (DIMENSIONLESS) |
| `set_enable(axis, *, on)` | BOOL |
| `engage_lock(axis)` / `disengage_lock(axis)` | — (spin/lock lanes) |
| `set_dither(axis, *, frequency, amplitude)` | frequency: Hz, amplitude: V (CoM lanes) |

**Status fields (Measured → proprioception)**, per axis: `frequency` (Hz, spin),
`displacement_i`/`displacement_q` (V), `magnitude` (V), `drive` (V), `locked` (BOOL),
`saturated` (BOOL). Plus device-level `drop_count_a`, `drop_count_b` (COUNT).

**Proprioception mapping**: *Commanded* = setpoints, gains, enables, dither; *Measured* = the status
fields above; *Inferred* = calibrated position from `magnitude` (via WP-CALIB scale) and spin-rate
trend. The schema-built control panel is the human surface; the AI reads the same declared surface.

---

## §7 Path-ownership map (exclusive; spans BOTH repos)

No two active packages own overlapping paths. **Framework changes are orchestrator-owned and each is
a gate** (they affect every downstream experiment) — a worker prepares the change on a branch, the
orchestrator reviews/merges upstream with the framework's CI green, and mirrors per "keep the two in step."

| Path | Owner (WP) | Notes |
|------|-----------|-------|
| **usphere-feedback-controller** | | |
| `regspec/specs/board_a.yaml`, `board_b.yaml` (+ generated `*_regs.v`, `registers_*.py`) | WP-SPEC | generation re-run only at freeze; generated files committed |
| `fpga/board_a/**` (top, block-design Tcl, xdc) | WP-BD-A | exclusive |
| `fpga/board_b/**` | WP-BD-B | exclusive |
| `host/stream_drain.py`, `host/hdf5_streamer.py`, DAQ plugin | WP-DAQ | §3/§5 contracts |
| `host/mimo_loop.py` (K) | WP-MIMO-HOST | §4 |
| `calibration/**` | WP-CALIB | EOM/AOM/piezo runbooks + scripts |
| `docs/**`, `roles/**`, `CLAUDE.md` | orchestrator | STATUS.md single-writer; DECISIONS.md append-only |
| **red-pitiya-feedback-controller (framework — gated)** | | |
| `rtl/io/adc_interface.v`, `rtl/dsp/{cic_decimator,comp_fir,dac_sine,nco_summer}.v`, `rtl/measurement/{lock_in,freq_counter}.v`, `regspec/**` (adc_fs knob) | WP-ADCFS | `ADC_FS ≠ FABRIC_CLK` parameterization + the lock_in 62.5 MS/s valid-strobe adaptation |
| `rtl/infra/streaming_buffer.v` | WP-FIFO | drop-detection + `words_per_record` |
| `rtl/infra/sync_io.v`, `constraints/red_pitaya.xdc` | WP-SYNC | S1/S2 Gen-2 retarget, `xc7z020` |
| `rtl/feedback/decouple.v` (new, bypassed stub) | WP-DECOUPLE-STUB | future MIMO plane |
| **SIMPLE-AI (consumed)** | | |
| `drivers/usphere_fpga/**` | WP-DRIVER | exclusive; §6 |

Interface/shared files (`docs/INTERFACES.md`, the frozen spec contract, all framework shared files)
are **orchestrator-only**.

---

## §8 Units & conventions

- **Driver boundary**: canonical SI (`Hz`, `V`; `COUNT` for raw counts, `%` where noted). Device-native
  units convert inside the driver.
- **Fixed-point** (reused from the spin controller): PID `gains` `Q4.12` signed; NCO tuning words per
  NCO phase width; lock-in outputs per the built `lock_in` block (confirmed at spec freeze).
- **Records**: little-endian; 16-bit fields pack low/high; `sample_count` MSB = `sync_flag`.
- **Register ports**: generated `<reg>_o` drive the PL; `<reg>_i` return PL status (framework convention).
- **Axis order**: `[x, y, z, spin]` in every matrix, vector, and enumeration.
- **Two clock domains** on each board: ADC/demod at 62.5 MS/s (valid-strobe), fabric/DAC at 125 MHz;
  one CDC at the measurement→control handoff.
