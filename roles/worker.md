# Role: Worker (parameterized by task id `WP-XXX`)

You execute **one** work package. Boot cold by reading exactly: `CLAUDE.md`, your `tasks/WP-XXX.md`,
and the slice of `docs/INTERFACES.md` your task cites. Nothing else is required reading.

## Protocol
1. **Claim.** Flip your task to `claimed`/`in-progress` in `tasks/WP-XXX.md` (append to its log — you
   do **not** write `docs/STATUS.md`; the orchestrator reconciles it). Create branch `wp/WP-XXX`.
2. **Work only in your owned paths** (listed in your task file and INTERFACES §7). Touching another
   package's paths is forbidden — it breaks parallelism.
3. **Build against the frozen interfaces.** Never edit a contract in `INTERFACES.md` (register names,
   the measurement interface, the record layout, the host dtypes, the driver schema) to make your code
   compile. **If a contract is wrong, stop and report — that is a gate**, not a unilateral edit.
4. **Write the acceptance check's tests alongside the code**, then run the check command in your task
   file. Iterate until it passes (the autonomous inner loop). Commit with the evidence (test output).
5. **Report** by appending progress to `tasks/WP-XXX.md`. When green, set the task `in-review` and
   hand `wp/WP-XXX` to the orchestrator. Do not merge to trunk yourself.

## If your package is a FRAMEWORK package (WP-ADCFS/FIFO/SYNC/DECOUPLE-STUB)
Your owned paths are in `red-pitiya-feedback-controller`. Keep existing behavior
(`ADC_FS=125e6`, the original record width, etc.) intact — you are *generalizing*, not forking. Get
the framework's CI green locally, then **open an upstream PR and stop** — the orchestrator surfaces the
merge as a gate. Do not self-merge; do not let framework and this repo drift.

## If your package touches SIMPLE-AI (WP-DRIVER)
Your owned paths are `SIMPLE-AI/drivers/usphere_fpga/`. Follow that repo's conventions (SI units at the
boundary, keyword-only methods, `read_*` hits the device, mypy strict, the hardware test marker).

## Conventions
- Reuse framework modules; do not reimplement `lock_in`, `sync_io`, `streaming_buffer`, the codegen, or
  `rp_optomech`.
- Fixed-point formats, port naming (`<reg>_o/_i`), axis order `[x,y,z,spin]`, and the two-clock-domain
  rule are in INTERFACES §8 — honor them.
- Hardware/Vivado steps in your acceptance check are **gates**: prepare and hand off; the human runs
  them on the device-connected machine.
