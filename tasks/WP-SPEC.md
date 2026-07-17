# WP-SPEC — Register specs for board A and board B

**Repo:** usphere-feedback-controller · **Branch:** `wp/WP-SPEC` · **Status:** docs/STATUS.md
**Owns (exclusive):** `regspec/specs/board_a.yaml`, `regspec/specs/board_b.yaml`, the generated
`fpga/board_a/board_a_regs.v` + `registers_board_a.py`, `fpga/board_b/board_b_regs.v` +
`registers_board_b.py`, `fpga/verify_regs.py`.
**Depends on:** none — Batch 0 root. (Uses the framework `regspec/` codegen as-is.)

## Objective
Author the two YAML register specs that are the single source of truth for each board's AXI bank, per
INTERFACES §1, and generate + commit the Verilog regfile, host Python module, and docs for each.
- `board_a.yaml`: shared header + sync + buffer(+drop) + reserved decouple regs + a **2-channel**
  `channels:` block (x, y) of the **lock-in** lane registers.
- `board_b.yaml`: same header/buffer/reserved + a z **lock-in** lane + a spin **freq-counter** lane
  (distinct lane register sets; see INTERFACES §1). Include `gate_cycles_spin`.

## Interfaces consumed
Framework `regspec/SCHEMA.md` (YAML format: `registers:` + `channels:` with auto-allocated offsets;
`source: const|input` for read-only regs). Buffer regs `buffer_read_count` (rw), `buffer_drop_count`
(ro/input), `buffer_words_per_record` (ro/const 7 for A, 6 for B).

## Interfaces provided
The generated `board_{a,b}_regs.v` (ports `<reg>_o` / `<reg>_i`) and `registers_board_{a,b}.py`
consumed by WP-BD-A/B, WP-MIMO-HOST, WP-DAQ, WP-DRIVER.

## Acceptance check (executable)
```
python regspec/gen_all.py regspec/specs/board_a.yaml --check
python regspec/gen_all.py regspec/specs/board_b.yaml --check
python fpga/verify_regs.py         # asserts register set == INTERFACES §1 (names/access/fields)
```
Pass = both `--check` clean (generated files in sync) and `verify_regs.py` exits 0.

## Notes / gotchas
Confirm the built `lock_in` I/Q output width ≤ int32 (INTERFACES §3). If wider, the streaming record
fields must widen — that is a **contract change → stop and raise a gate**, do not silently alter it.

## Progress log
- (append)
