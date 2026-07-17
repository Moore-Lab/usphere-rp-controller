# WP-DRIVER — SIMPLE-AI Layer-2 driver

**Repo:** SIMPLE-AI · **Branch:** `wp/WP-DRIVER` · **Status:** docs/STATUS.md
**Owns (exclusive):** `SIMPLE-AI/drivers/usphere_fpga/**`
(`__init__.py`, `driver.py`, `schema.py`, `transport.py`, `exceptions.py`), `SIMPLE-AI/tests/test_usphere_fpga.py`.
**Depends on (must be `done`):** WP-SPEC. *(Parallel with WP-BD-A/B.)*

## Objective
Expose the whole instrument as one SIMPLE-AI Layer-2 driver (mirror `drivers/edwards_tic/`), wrapping
both `BoardSession`s and presenting the four axes as a single device, per INTERFACES §6. Declare every
control (setpoints, gains, enables, lock engage/disengage, dither) and status field (per-axis
frequency/I/Q/magnitude/drive/lock/saturation + device drop counts) in the schema, all **canonical
SI**, public methods keyword-only after the positional `axis` enum; `read_*` always hit the device.

## Interfaces consumed
`drivers/schema.py` (`Kind`, `Unit`, `Range`, `Parameter`, `StatusField`, `DriverSchema`). INTERFACES
§6 (the declared surface + proprioception mapping) and §1 (register names via `registers_board_{a,b}.py`).

## Interfaces provided
`USPHERE_FPGA_SCHEMA` + `USphereFPGADriver` for proprioception (Commanded/Measured/Inferred), the
schema-built control panel, and the AI decision-maker.

## Acceptance check (executable)
```
cd <SIMPLE-AI> && uv run pytest tests/test_usphere_fpga.py && uv run mypy --strict drivers/usphere_fpga
```
Pass = schema validates (bounds/units/choices); driver conforms to the `Driver` protocol; a
simulated-transport test exercises `set_setpoint`/`set_gains`/`engage_lock`/`read_*`/`status`; mypy
strict clean.

## Notes / gotchas
Convert device-native units to SI inside the driver. Do not cache device state — caching is the
proprioception layer's job. Mark hardware-touching tests with the project's hardware marker (skipped
without a board).

## Progress log
- (append)
