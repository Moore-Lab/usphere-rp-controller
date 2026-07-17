# WP-FIFO — streaming_buffer drop-detection + parameterized record  [FRAMEWORK · GATED]

**Repo:** red-pitiya-feedback-controller (upstream) · **Branch:** `wp/WP-FIFO` · **Status:** STATUS.md
**Owns (exclusive):** framework `rtl/infra/streaming_buffer.v` and `rtl/tb/tb_streaming_buffer.v`.
**Depends on:** none — Batch 0 root.

## Objective
Extend the circular BRAM buffer to the FIFO/drop contract in INTERFACES §3:
- Parameterize `words_per_record` (7 for board A, 6 for board B) — currently fixed at 4.
- Keep `write_count` (monotonic) + `write_ptr`; add a **host-writable `read_count`** input and a
  `drop_count` output. **Writer never stalls**: when `write_count − read_count == depth`, overwrite
  the oldest record and increment `drop_count`.
- Preserve the sync-flag semantics (bit[31] of the record's `sample_count` word set on the first
  record after `sync_reset`).

## Interfaces consumed / provided
Consumes `gate_done` (write pulse) + `sync_reset`. Provides the buffer + status regs
(`buffer_write_ptr/write_count/read_count/drop_count/depth/words_per_record`) used by WP-BD-A/B and
drained per INTERFACES §4/§5.

## Acceptance check (executable)
```
iverilog -o sb.out rtl/tb/tb_streaming_buffer.v rtl/infra/streaming_buffer.v && vvp sb.out
```
Pass = testbench asserts: (a) records written at the parameterized width/offsets; (b) an induced
overrun leaves `drop_count` == number of overwritten records; (c) advancing `read_count` frees space
and stops drops; (d) sync flag set on the first post-`sync_reset` record. **Then upstream PR; merge with CI green (GATE).**

## Notes / gotchas
Back-pressure is deliberately absent — overwrite-oldest protects the real-time writer. Do not add a
stall path.

## Progress log
- (append)
