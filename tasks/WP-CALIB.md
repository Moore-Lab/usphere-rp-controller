# WP-CALIB — Actuator calibration + coupling matrix  [commissioning-gated]

**Repo:** usphere-feedback-controller · **Branch:** `wp/WP-CALIB` · **Status:** docs/STATUS.md
**Owns (exclusive):** `calibration/**` (runbooks + `build_calibration.py` + helpers).
**Depends on (must be `done`):** WP-MIMO-HOST, WP-DAQ. *(Real values produced at commissioning — Batch 2, gated.)*

## Objective
Deliver the procedures + scripts that turn the built instrument into a calibrated one:
- **EOM torque-vs-voltage** (spin) — reproduce the Monteiro-2018 Fig. 2a style curve for this sphere.
- **AOM voltage-vs-z-displacement**; **piezo tip-tilt voltage-vs-x/y-displacement**.
- **Magnitude→position scale** per CoM axis (from `meas_mag`) and the **4×4 coupling matrix K**
  (perturb one axis with a known impulse, watch the response on all axes, fit K).
Emit `trap_calibration.npz` (K + per-axis scales) consumed by WP-MIMO-HOST.

## Interfaces consumed
INTERFACES §4 (K axis order, streamed measurements), §5 (HDF5 data). Runs the WP-MIMO-HOST loop + the
WP-DAQ streamer.

## Interfaces provided
`trap_calibration.npz` + the commissioning runbook (cross-talk characterization → decide whether the
future on-FPGA decoupling plane is needed).

## Acceptance check (executable)
```
python calibration/build_calibration.py --input <recorded|synthetic> --out trap_calibration.npz
```
Pass = emits an `.npz` with a 4×4 `K` and per-axis position scales; the runbook checklist is complete.
**Real calibration perturbs a trapped sphere — a human gate; run only on the bench with sign-off.**

## Notes / gotchas
This package is where cross-talk is **characterized**: if K's off-diagonal terms need in-band
deterministic cancellation the host loop can't deliver, that motivates wiring the reserved on-FPGA
`decouple` plane (a future, gated change). Do not actuate a real sphere without the per-axis
first-closed-loop gate having passed.

## Progress log
- (append)
