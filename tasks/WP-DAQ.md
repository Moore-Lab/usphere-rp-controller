# WP-DAQ — HDF5 bulk streamer + usphere-DAQ scalar plugin

**Repo:** usphere-feedback-controller (+ a plugin file for usphere-DAQ) · **Branch:** `wp/WP-DAQ` · **Status:** docs/STATUS.md
**Owns (exclusive):** `host/stream_drain.py`, `host/hdf5_streamer.py`, the `usphere-DAQ` RP plugin
module, `host/tests/test_streamer.py`.
**Depends on (must be `done`):** WP-SPEC, WP-FIFO. *(Parallel with WP-BD-A/B.)*

## Objective
Two data paths into the **same run's HDF5** (INTERFACES §5):
1. **Bulk streamer** — drain each board via the daemon `RB` block-read into `StreamReader` records;
   append to chunked datasets `/beads/rp_stream/board_a` (`DT_BOARD_A`) and `/board_b` (`DT_BOARD_B`)
   with attrs `run_start_unix`, `gate_hz`, `board_id`, `sample_count_start` (ms-level alignment to the
   NI-6363; no hardware sync line).
2. **Scalar plugin** — conform to the existing `usphere-DAQ` plugin protocol
   (`MODULE_NAME="RP_FEEDBACK"`, `DEVICE_NAME`, `CONFIG_FIELDS`, `DEFAULTS`, `read(config)->dict`,
   `test(config)->(bool,str)`), returning the current scalars for the GUI/log.

## Interfaces consumed
INTERFACES §3 (record dtypes), §5 (dataset layout + plugin contract), §4 (drop handshake). Reuses
`rp_optomech` + the `usphere-DAQ` plugin API (`daq_core`).

## Acceptance check (executable)
```
pytest host/tests/test_streamer.py
```
Pass = synthetic FIFO bytes → HDF5 datasets with the frozen dtypes + required attrs; the plugin's
`read`/`test` return the scalar dict in simulation mode (no hardware).

## Notes / gotchas
The RP bulk stream is a separate dataset from the DAQ's scalar channels — coordinate on the common
run-start timestamp, do not try to interleave at sample level. Tight RP↔NI sync is explicitly out of
scope (future daisy-chained board).

## Progress log
- (append)
