# WP-DECOUPLE-STUB — bypassed on-FPGA decoupling block  [FRAMEWORK · GATED]

**Repo:** red-pitiya-feedback-controller (upstream) · **Branch:** `wp/WP-DECOUPLE-STUB` · **Status:** STATUS.md
**Owns (exclusive):** framework `rtl/feedback/decouple.v` (new), `rtl/tb/tb_decouple.v` (new).
**Depends on:** none — Batch 0 root.

## Objective
Create the reserved hook for the FUTURE on-FPGA cross-talk-cancellation plane (ARCH §3). A fixed-point
NxN decoupling block that, when `decouple_bypass=1` (the reset default), passes each channel's control
value through **bit-exact**; when `bypass=0`, applies a matrix `y = M·x` with coefficients from
reserved `decouple_coeff` registers. It is instantiated but bypassed in v1 block designs — this
package delivers the module + tb only, not the wiring.

## Interfaces consumed / provided
Consumes `decouple_bypass` + `decouple_coeff[..]` (INTERFACES §1 reserved regs) and per-axis control
values. Provides the (initially transparent) block WP-BD-A/B instantiate in the bypassed slot.

## Acceptance check (executable)
```
iverilog -o dec.out rtl/tb/tb_decouple.v rtl/feedback/decouple.v && vvp dec.out
```
Pass = bypass path is bit-identical to input; a 2×2 non-bypass case computes the fixed-point matrix
product within tolerance. **Upstream PR; merge with CI green (GATE).**

## Notes / gotchas
Do not wire this into the live control path in v1 — it must be provably transparent so it cannot
perturb the instrument before the cross-talk is characterized at commissioning.

## Progress log
- (append)
