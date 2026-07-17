# PLAN — `usphere-feedback-controller`

Work packages, the dependency DAG, parallel batches, and each package's **executable** acceptance
check. Per-package detail lives in [`tasks/<id>.md`](../tasks) (single source of truth); this file is
the map. Live state is in [`STATUS.md`](STATUS.md). Contracts are frozen in
[`INTERFACES.md`](INTERFACES.md); the ownership map there is authoritative for owned paths.

**Two repos.** Framework packages (WP-ADCFS/FIFO/SYNC/DECOUPLE-STUB) modify
`red-pitiya-feedback-controller` and are **gated** (each is an upstream PR the orchestrator reviews +
merges with framework CI green, then mirrors). Instrument packages modify this repo (and WP-DRIVER
modifies `SIMPLE-AI`). No two active packages own overlapping paths.

---

## Work packages

| ID | Objective (see task file) | Owns | Acceptance check (command → pass/fail) |
|----|---------------------------|------|-----------------------------------------|
| **WP-ADCFS** | Parameterize the RTL library on `ADC_FS ≠ FABRIC_CLK` (62.5 MS/s ADC, 125 MHz fabric/DAC). | framework `rtl/io`,`rtl/dsp`,`regspec` | `ADC_FS=62500000 scripts/run_sims.sh` green **and** `tb_lane_datapath` asserts commanded==measured at 62.5 MS/s ADC. Upstream PR, CI green. |
| **WP-FIFO** | `streaming_buffer.v`: parameterize `words_per_record`; add drop-detection (`write_count`, host `read_count`, `drop_count`, overwrite-oldest). | framework `rtl/infra/streaming_buffer.v` (+ tb) | `iverilog … tb_streaming_buffer.v && vvp` — induced overrun asserts `drop_count`==overwritten count; `read_count` reconciles fill; sync flag on first post-`sync_reset` record. Upstream PR. |
| **WP-SYNC** | Retarget `sync_io.v` + `red_pitaya.xdc` to S1/S2 Gen-2 daisy pins + `xc7z020`. | framework `rtl/infra/sync_io.v`,`constraints/red_pitaya.xdc` | `iverilog … tb_sync_io.v && vvp` green **and** `vivado -mode batch -source fpga/drc_gen2.tcl` → 0 DRC errors *(Vivado step gated)*. Upstream PR. |
| **WP-DECOUPLE-STUB** | New `decouple.v`: NxN fixed-point decoupling, **bypassed** when `decouple_bypass=1`. | framework `rtl/feedback/decouple.v` (+ tb) | `iverilog … tb_decouple.v && vvp` — bypass path bit-exact; a 2×2 non-bypass case computes the matrix product. Upstream PR. |
| **WP-SPEC** | Author `board_a.yaml` (x,y lock-in) + `board_b.yaml` (z lock-in + spin freq-counter) per INTERFACES §1; generate + commit regfiles/py/docs. | `regspec/specs/*`, generated `fpga/*/…_regs.*` | `python regspec/gen_all.py … --check` (both) **and** `python fpga/verify_regs.py` confirms the register set == INTERFACES §1 incl. buffer + reserved regs. |
| **WP-BD-A** | `fpga/board_a/`: structural top + block-design Tcl + xdc — `board_a_regs` + 2 lock-in lanes + `streaming_buffer(7)` + `sync_io(slave)` + reserved interboard/decouple(bypassed). | `fpga/board_a/**` | `iverilog … fpga/board_a/src/*.v <framework rtl>` elaborates (smoke) **and** `scripts/build_and_test.sh board_a` → WNS ≥ 0 *(Vivado + board gated)*. |
| **WP-BD-B** | `fpga/board_b/`: top + Tcl + xdc — `board_b_regs` + z lock-in lane + spin freq-counter lane + `streaming_buffer(6)` + `sync_io(master)` + reserved. | `fpga/board_b/**` | same shape as WP-BD-A for `board_b`. |
| **WP-MIMO-HOST** | `host/mimo_loop.py`: `FeedbackController(K)` over `[x,y,z,spin]`, drains both boards, applies K, writes setpoints, runs the drop handshake. | `host/mimo_loop.py`,`host/tests/test_mimo_loop.py` | `pytest host/tests/test_mimo_loop.py` — K-solve unit test + loop against a sim/loopback board at ≥ requested rate; drop handshake reconciles. |
| **WP-DAQ** | `host/stream_drain.py` + `host/hdf5_streamer.py` + the `usphere-DAQ` scalar plugin, per INTERFACES §5. | `host/stream_drain.py`,`host/hdf5_streamer.py`, DAQ plugin, tests | `pytest host/tests/test_streamer.py` — synthetic FIFO → HDF5 datasets with frozen dtypes + `run_start_unix`/`gate_hz` attrs; plugin `read`/`test` return the scalar dict in sim mode. |
| **WP-DRIVER** | `SIMPLE-AI/drivers/usphere_fpga/`: schema + driver + transport + exceptions, per INTERFACES §6. | `SIMPLE-AI/drivers/usphere_fpga/**` | `cd SIMPLE-AI && uv run pytest tests/test_usphere_fpga.py && uv run mypy --strict drivers/usphere_fpga` — schema validates; driver conforms to the `Driver` protocol; sim-transport exercises set/engage/read. |
| **WP-CALIB** | `calibration/`: runbooks + scripts — EOM torque-vs-V, AOM V-vs-z, piezo V-vs-x/y; emit `trap_calibration.npz` (K + magnitude→position scales). | `calibration/**` | `python calibration/build_calibration.py --input <recorded|synthetic> --out trap_calibration.npz` emits K + scales; runbook checklist complete. *(Real calibration is commissioning-gated.)* |

---

## Dependency DAG

```
        WP-SPEC ─┐
       WP-ADCFS ─┤                                  ┌─ WP-BD-A ─┐
        WP-FIFO ─┼─ (all Batch 0, parallel) ───────►┤           ├─► [HW bring-up + build gates]
        WP-SYNC ─┤                                  └─ WP-BD-B ─┘        │
 WP-DECOUPLE-STUB┘                                                       ▼
                    WP-SPEC + WP-FIFO ─────────────► WP-MIMO-HOST ──┐
                                       ─────────────► WP-DAQ         ├─► WP-CALIB
                                       ─────────────► WP-DRIVER ─────┘   (commissioning)
```

- **WP-BD-A/B** need: WP-SPEC (regfile), WP-ADCFS (parameterized lane), WP-FIFO (buffer), WP-SYNC
  (sync_io), WP-DECOUPLE-STUB (decouple.v).
- **WP-MIMO-HOST / WP-DAQ / WP-DRIVER** need only WP-SPEC (register module / dtypes) + WP-FIFO
  (record + drop semantics) — they do **not** wait on the block designs, so they run in parallel with
  WP-BD-A/B.
- **WP-CALIB** consumes WP-MIMO-HOST (K) + WP-DAQ (data); real values are produced at commissioning.

## Parallel batches

- **Batch 0 (5-wide):** WP-SPEC · WP-ADCFS · WP-FIFO · WP-SYNC · WP-DECOUPLE-STUB — disjoint paths
  (four framework files + the instrument spec). All sim/codegen-verifiable, no hardware.
- **Batch 1 (5-wide, after Batch 0):** WP-BD-A · WP-BD-B · WP-MIMO-HOST · WP-DAQ · WP-DRIVER —
  disjoint paths across the two repos.
- **Batch 2 (serial, gated):** two-board sync bring-up (hardware) → per-board bitstream builds
  (Vivado, WNS ≥ 0) → first closed loop per axis on real optics → **WP-CALIB** (characterize
  cross-talk, calibrate K + scales). Each step is a human gate.

## Gates
Scope sign-off *(GATE 0 — done)* · interface freeze *(GATE 1 — this workspace)* · **each** framework
upstream merge · **each** Vivado bitstream build (WNS ≥ 0, `-jobs 1`) · firmware load · two-board sync
bring-up · **first closed loop on real optics, per axis** · coupling-matrix calibration (perturbs a
real trapped sphere). Everything between gates runs autonomously (Part IV inner loop).

## Notes carried into execution (not blockers)
- **Spin gate length / PLL** (INTERFACES §2, ARCH §3): at 10s-of-kHz a 100 µs gate gives few cycles;
  WP-BD-B chooses a longer spin gate or the optional digital PLL and validates against a known tone.
- **`lock_in` I/Q width** (INTERFACES §3): confirm ≤ int32 during WP-SPEC; if wider, widen the record
  fields — a contract change, so it is a gate.
