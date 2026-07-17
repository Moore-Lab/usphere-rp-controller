# WP-ADCFS — Parameterize the RTL library on ADC_FS ≠ FABRIC_CLK  [FRAMEWORK · GATED]

**Repo:** red-pitiya-feedback-controller (upstream) · **Branch:** `wp/WP-ADCFS` · **Status:** STATUS.md
**Owns (exclusive):** framework `rtl/io/adc_interface.v`, `rtl/dsp/cic_decimator.v`,
`rtl/dsp/comp_fir.v`, `rtl/dsp/dac_sine.v`, `rtl/dsp/nco_summer.v`, and any `regspec` `adc_fs` knob.
**Depends on:** none — Batch 0 root.

## Objective
The reused lane assumes ADC sample rate == fabric clock == 125 MHz. On the STEMlab 65-16 TI the ADC
runs at **62.5 MS/s** while fabric and DAC run at **125 MHz**. Parameterize the library so a build can
declare `ADC_FS` independent of `FABRIC_CLK`:
- `adc_interface`/capture consume a **valid-strobe at 62.5 MS/s** (every other fabric cycle), not
  every cycle.
- `cic_decimator`, `comp_fir` derive rates against `ADC_FS`; the **demod NCO reference runs in the
  62.5 MS/s domain**, the **output NCO / `dac_sine` at 125 MS/s** — introduce the single CDC at the
  measurement→control handoff (ARCH §2).
- Regenerate filter/NCO constants for `ADC_FS=62.5e6`.

## Interfaces consumed / provided
Consumes the measurement-block contract (unchanged). Provides the parameterized modules WP-BD-A/B
instantiate.

## Acceptance check (executable)
```
ADC_FS=62500000 scripts/run_sims.sh                       # framework sims green
iverilog -o lane.out rtl/tb/tb_lane_datapath.v <deps> && vvp lane.out   # commanded==measured @ 62.5 MS/s ADC
```
Pass = all sims green with `ADC_FS=62.5e6`; the lane testbench asserts commanded frequency ==
measured within tolerance at the new rate. **Then open the upstream PR; merge only with framework CI green (GATE).**

## Notes / gotchas
Keep 125-14 behavior (`ADC_FS=125e6`) bit-identical — this is a generalization, not a fork. Carry the
`launch_runs -jobs 1` / WNS gotchas forward (framework `rtl/README.md`).

## Progress log
- (append)
