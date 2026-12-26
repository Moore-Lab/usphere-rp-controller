# FPGA Debrief — `rp-usphere-board-a`

Written 2026-07-23. Sections are separated by `FILE:` banners. Evidence tags: `[verified-run]`
(executed now), `[verified-artifact]` (file on disk inspected now), `[recalled]` (session context
only, unverified). Reusability: `G` general · `C:<class>` class-general · `P` project-only.

---

FILE: 00_overview
=================

| field | value |
|---|---|
| date | 2026-07-23 |
| role slug | `rp-usphere-board-a` |
| repo root | `C:\Users\yalem\OneDrive\Desktop\usphere-feedback-controller` |
| git commit | `ebf75a5f44b275d3cb8f057106f13dbcd24b4834` on `master` `[verified-run]` |
| target device | AMD/Xilinx Zynq-7020, part **`xc7z020clg400-1`**, on a **Red Pitaya STEMlab 65-16 TI** (RedPitaya model id `Z20_ll`; `profiles -i` = `29`, `profiles -f` = `z20_125_ll`) `[verified-run]` (profiles values `[recalled]`) |
| toolchain | Vivado **v2025.2.1** (64-bit), SW Build 6403652, Thu Mar 19 2026 · Icarus Verilog **11.0 (stable, d3b0992)** · Python **3.9.5** · Verilog-2001/2012 + vendored SystemVerilog `[verified-run]` |
| host OS | Windows 11 Pro, **10.0.26200.8875**; shell MINGW64 (Git Bash) 3.5.7 `[verified-run]` |
| **outcome** | **Timing-clean bitstream, deployed to real silicon, register bank + measurement pipeline verified live on hardware — but the ADC front-end does NOT capture.** Six independent faults found and fixed; one open, localized to a single signal. Not in closed-loop service. |

**The project.** A two-board Red Pitaya feedback controller for a levitated silica microsphere
(Yale/Moore Lab), replacing an NI PXIe-7856R FPGA. Four control axes: three centre-of-mass axes
(x, y, z — ~100 Hz, lock-in demodulation → AOM/piezo) plus one spin axis (tens of kHz,
frequency-counter → EOM). Board A (mine) is the **slave**, carrying CoM x and y. Board B is the
master (z + spin). It is built **on** an existing in-house framework repo
(`red-pitiya-feedback-controller`, a git submodule) — RTL library, lock-in, sync, streaming core,
register codegen — and generalizable improvements go back upstream as PRs.

**What made it complex.** (1) The 65-16 TI has a **serial-LVDS ADC** (TI/ADI AD3663) needing
ISERDESE2 + IDELAYE2 + IDELAYCTRL deserialization, where the framework had only ever driven the
125-14's parallel ADC. (2) We hot-load bitstreams into a **running RedPitaya Linux**, so the PS half
of the SoC is configured by someone else's boot process — a class of coupling I did not anticipate
and which produced the single hardest bug. (3) Frozen interface contracts (`docs/INTERFACES.md`)
that changing is itself a human gate. (4) Vivado build turnaround ~20–30 min `[recalled]`, which
makes "just try it" a terrible debugging strategy and shapes everything below.

**My scope.** Board A end-to-end: RTL top, block design, constraints, Vivado build, bitstream
deployment, and hardware bring-up of the ADC front-end. Plus the repo-level bring-up tooling
(`scripts/`) and the ADC diagnostic register extension.

**Other sessions' territory** `[other-session]`: Board B (`fpga/board_b/`) — same ADC rework will be
needed there and is not done. The host MIMO loop (`host/`), the HDF5/DAQ plugin, the SIMPLE-AI
driver (`SIMPLE-AI/drivers/usphere_fpga/`), and calibration (`calibration/`) were built by other
sessions. Framework RTL is `[shared]` — I consumed it and raised two pipelining changes against it;
a later session (2026-07-20) landed the PID one. I report only my side.

**Pipeline from my seat, one line.** Edit RTL/XDC/Tcl → `iverilog` smoke-elaborate (seconds) →
`vivado -mode batch` create-project + synth + impl + bitstream (~20–30 min) → read the timing
*and warning* reports → `.bit`→byte-swapped `.bin` → scp → three-step ADC handoff + FPGA-manager
load → on-board `/dev/mem` register poke → diagnose → repeat.

---

FILE: 01_pipeline
=================

## Stage table

### 1. Edit
Inputs: `.v` / `.sv` / `.xdc` / `.tcl` / `.yaml`. No lint stage existed — Icarus elaboration served
as lint. **`G`**

### 2. Register codegen (source of truth → generated artifacts)
- **Purpose.** `regspec/specs/board_a.yaml` is the single source of truth for the register map;
  three artifacts are generated from it and must never be hand-edited.
- **Command** `[verified-artifact]`, `regspec/gen_all.py` read now:
  ```
  python regspec/gen_all.py regspec/specs/board_a.yaml            # generate
  python regspec/gen_all.py regspec/specs/board_a.yaml --check    # verify no drift
  ```
- **Outputs.** `fpga/board_a/board_a_regs.v` (AXI4-Lite slave, 296 lines),
  `fpga/board_a/registers_board_a.py` (host module, 249 lines),
  `fpga/board_a/board_a_registers.md` (docs table). `[verified-run]` (line counts)
- **Acceptance.** `--check` exits 0 and prints `in sync:` per file. Executable, binary. **`G`**
- **Cost.** < 2 s `[recalled]`.

### 3. Smoke elaboration (the cheap gate that caught the most)
- **Purpose.** Prove the *composition* wires up — port/width mismatches across ~17 source files —
  which per-module testbenches structurally cannot catch.
- **Command** `[verified-artifact]` (`fpga/board_a/elaborate.sh`, read in full now):
  ```
  bash fpga/board_a/elaborate.sh
  # internally: iverilog -g2012 -DSIM -DZ20_LL -s board_a_top -o build/board_a_top.vvp <17 srcs>
  ```
- **Acceptance.** Exit 0 + `PASS: board_a_top elaborated cleanly`. **`G`**
- **Cost.** ~2–5 s `[recalled]`. **This ratio — seconds vs ~25 min — is the single most important
  economic fact in FPGA work.** Everything you can push left of synthesis, push.
- **Key design decision `C:vivado`:** Icarus cannot elaborate Xilinx hard macros, so
  `fpga/board_a/sim_xil_stubs.v` (179 lines `[verified-run]`) provides behavioural stand-ins for
  IBUF/IBUFDS/IBUFGDS/OBUFDS/BUFG/BUFIO/BUFR/IDELAYE2/ISERDESE2/IDELAYCTRL/PLLE2_ADV, and
  `sim_primitives.v` (40 lines) for ODDR. **These files are deliberately NOT added to the Vivado
  project** — synthesis must bind the real UNISIMs. Adding them would shadow the hard macros and
  silently produce a design that captures nothing. The elaborate script says so in a comment; that
  comment is load-bearing.

### 4. Vivado build (project mode, headless batch)
- **Command** `[verified-artifact]` (`fpga/board_a/build.tcl`, 61 lines, read now):
  ```
  "C:/AMDDesignTools/2025.2.1/Vivado/bin/vivado.bat" -mode batch -nojournal -nolog \
      -source fpga/board_a/build.tcl
  ```
  `build.tcl` sources `create_project.tcl` (which sources `create_block_design.tcl`), then
  `launch_runs synth_1 -jobs 1` → `launch_runs impl_1 -to_step write_bitstream -jobs 1`.
- **`-jobs 1` is deliberate** `C:vivado`: parallel per-IP synth spawn segfaulted
  `report_utilization` in the framework's experience `[verified-artifact — comment in build.tcl]`.
- **Outputs.** `.../board_a.runs/impl_1/system_wrapper.bit` (4,045,692 bytes `[recalled]`),
  plus timing/utilization reports.
- **Acceptance as originally defined.** `WNS >= 0`. **This turned out to be an inadequate gate —
  see §05 blind-instrument table and §06 #2.** The gate I would now write is in §07.
- **Cost.** ~20–30 min wall clock `[recalled]`; bitstream mtime `07-19 23:49` `[verified-run]`.
- **Failure modes hit.** BD Tcl errors (`BD 41-701` connect_bd_net with a nonexistent pin);
  DRC `UCIO-1` from an XDC/port name mismatch; timing violations; and — most costly — **constraints
  that silently matched nothing and were discarded with only a CRITICAL WARNING.**

### 5. Bitstream conversion + deploy
- **Purpose.** The Zynq FPGA manager wants a **byte-swapped `.bin`**, not a Vivado `.bit`. Feeding
  it a `.bit` fails with *"must be a byte swapped .bin file"* `[recalled]`. A naive whole-file swap
  also fails — the `.bit` has a TLV header that must be stripped first.
- **Command** `[verified-artifact]` (`scripts/bit2bin.py`, 23 lines; `scripts/deploy_board_a.sh`, 11):
  ```
  python scripts/bit2bin.py <in.bit> <out.bin>
  bash scripts/deploy_board_a.sh <in.bit> [root@ip]
  ```
- **Acceptance.** `bit2bin.py` prints `sync word 0x66 55 99 aa present: True` — a real self-check,
  because the swapped sync word `0xAA995566` must appear in the first ~200 bytes. **`C:zynq`**
- **Cost.** < 2 s + ~5 s scp `[recalled]`.

### 6. ADC configuration handoff (project-specific but the *pattern* generalizes)
- **Purpose.** The AD3663's 2-wire/16-bit mode (SPI reg `0x07 = 0x4B`) is **not** its power-on
  default, and the SPI master that writes it lives in **RedPitaya's `v0.94` overlay bitstream** —
  reached over `/dev/mem` at `fpga_base 0x40000000 + 0x50`, which is *our own register base*. So
  `rp_power_on -C2` can never be run against our bitstream; it would scribble on our `meas_*`
  registers instead of reaching the ADC.
- **Command** `[verified-artifact]` (`scripts/adc_reconfig.sh`, 44 lines, runs on the board):
  ```
  MODEL=$(/opt/redpitaya/bin/profiles -f)                       # z20_125_ll
  cp /opt/redpitaya/fpga/$MODEL/v0.94/fpga.bit.bin /lib/firmware/rp094.bin
  echo 0 > /sys/class/fpga_manager/fpga0/flags
  echo rp094.bin > /sys/class/fpga_manager/fpga0/firmware      # 1. vendor bitstream back
  /opt/redpitaya/bin/rp_power_on -C2                           # 2. configure the ADC
  cp ours.bin /lib/firmware/board_a.bin
  echo board_a.bin > /sys/class/fpga_manager/fpga0/firmware    # 3. our bitstream
  ```
- **Why not `mkoverlay.sh`.** `/opt/redpitaya/sbin/mkoverlay.sh v0.94` fails once the boot-time
  device-tree overlay is live: `Error: Overlay already exists in the live tree` `[recalled, observed
  twice]`. The overlay only supplies device-tree nodes that are already present, so loading the same
  `fpga.bit.bin` straight through the FPGA manager is equivalent and works.
- **Acceptance.** `cat /sys/class/fpga_manager/fpga0/state` → `operating`. **Weak** — see §05.
- **⚠ This fix is currently UNCOMMITTED** (`git status` shows `M scripts/adc_reconfig.sh`
  `[verified-run]`). A load-bearing bring-up fix living only in the working tree is exactly the kind
  of thing that evaporates. Committing it is the first thing the next session should do.

### 7. Hardware test
- **Register-level:** a Python script over SSH doing `mmap` on `/dev/mem` at `0x40000000`.
- **Commands** `[verified-artifact]`:
  ```
  python3 fpga/board_a/adc_diag.py            # on the board: names ONE failure case
  python3 fpga/board_a/bringup_loopback.py <ip>   # host-side, 4 shape checks
  ```
- **Acceptance.** `adc_diag.py` must print `HEALTHY`; `bringup_loopback.py` all four checks PASS.
- **Cost.** seconds. **This is where all the information was, and I under-invested in it early.**

## The loops that actually dominated

### Loop A — the bring-up loop (the expensive one)
`edit → 25 min build → convert → deploy → read registers → still zero → hypothesize → repeat.`
Ran roughly **eight times** `[recalled]`. What broke each cycle is the six-fault table in §05.
**What converged it:** not any single fix — it was adding **on-chip observability** (§03,
`adc_debug_status` / `adc_valid_count` / `adc_raw_sample` / `adc_frame_debug`). Before those
registers, every cycle produced one bit of information ("still zero"). After them, one cycle
produced a *named* failure case. I should have built them **first**, not sixth. `G`

### Loop B — the timing-closure loop
Three faults, each requiring a build: lock-in magnitude chain −5.19 ns (fixed by pipelining, a
framework change); a mixer path −4.64 ns (fixed by a *legitimate* multicycle — `adc_stb` genuinely
gates every other cycle); a config-register path −0.32 ns (multicycle from a quasi-static register).
Then a fourth, late: the PID integrator path oscillating between +0.292 and −0.066 ns across builds
**with no RTL change** — pure placement luck. `[recalled; final numbers verified-artifact]`
**Converged by** enabling `phys_opt_design` pre+post route as a stopgap and raising a framework
pipelining task; a later session landed it `[verified-artifact — DECISIONS.md diff, submodule
commit 58744d2 on wp/WP-PID-PIPE]`.

### Loop C — the "my edit didn't do anything" loop
**Four separate edits this session appeared to succeed and changed nothing.** This is its own loop
because each costs a full build to discover. Enumerated in §06 #3. `G`

---

FILE: 02_environment
====================

## OS and shell
Windows 11 Pro 10.0.26200.8875 `[verified-run]`. Two shells available and **they are not
interchangeable**: PowerShell 5.1 and MINGW64/Git Bash. I used Git Bash throughout for POSIX
scripting. `P`/`C:windows-fpga`

## Vendor toolchain
- **Vivado ML v2025.2.1 (64-bit)**, SW Build 6403652 (2026-03-19), IP Build 6403511 `[verified-run]`.
- Install path: `C:\AMDDesignTools\2025.2.1\Vivado\` — invoked as
  `C:/AMDDesignTools/2025.2.1/Vivado/bin/vivado.bat` `[verified-run]`.
- **`Tool Version Limit: 2025.11`** `[verified-run]` — a licence/version horizon printed by
  `-version`. Worth recording; it will eventually block upgrades.
- **Licensing.** No licence obstacle encountered headlessly for `xc7z020` (a WebPACK-class part).
  Everything ran `-mode batch` with no GUI and no licence server. `C:vivado`
- **Headless invocation.** *Project mode*, scripted:
  ```
  vivado.bat -mode batch -nojournal -nolog -source fpga/board_a/build.tcl
  ```
  `-nojournal -nolog` keeps the repo clean (Vivado otherwise litters `vivado.jou`/`vivado.log` in
  cwd). Stray artifacts still appear: `dfx_runtime.txt`, `retry_open_fs.log`, `retry_open_nr.log`
  are all currently untracked in the repo root `[verified-run]` — **add them to `.gitignore`.**
- **A gotcha for Windows automation `C:windows-fpga`:** launching Vivado via `Start-Process` with a
  nested `cmd.exe /c` never actually started it — silent no-op. Use the PowerShell call operator
  (`& "path" args`) or plain Bash invocation directly. `[recalled]`

## Simulator
Icarus Verilog **11.0 (stable) (d3b0992)** `[verified-run]`. `iverilog -g2012` for SystemVerilog-lite
constructs in the vendored files. **No** XSim/Questa/Verilator/cocotb used. No waveform-based
debugging at all this session — all simulation acceptance was self-checking text output.

## HDL
Verilog-2001 for our RTL; the vendored RedPitaya files are SystemVerilog (`.sv`) and are added to
Vivado with `file_type SystemVerilog` explicitly `[recalled]`.

## Host-side toolchain
- **Python 3.9.5** at `C:\Users\yalem\AppData\Local\Programs\Python\Python39` `[verified-run]`.
- **⚠ Bare `python` on this machine is a broken Microsoft Store stub** that prints *"Python was not
  found; run without arguments to install from the Microsoft Store"* and exits 49. Every script run
  must prepend the real interpreter:
  ```
  export PATH="/c/Users/yalem/AppData/Local/Programs/Python/Python39:$PATH"
  ```
  `[verified-run — reproduced twice this session, once mid-task]` `P` (but the *class* — a shim
  earlier on PATH than the real interpreter — is `G`).
- `PYTHONPATH` on Windows uses **`;`** as separator, not `:`. Using `:` fails silently-ish.
  `[recalled]` `C:windows-fpga`
- On-board Python is **python3** (RedPitaya Linux); host is 3.9. Scripts that run in both places must
  be 2/3-safe-ish — `bringup_loopback.py` opens with `from __future__ import print_function`
  `[verified-artifact]`.

## Platform plumbing (Zynq-7020 + Red Pitaya) — `C:zynq`, `C:redpitaya`
This is where the hardest lesson lives.

- **PS/PL split.** The Zynq PS (dual Cortex-A9) boots Linux from SD; the PL is loaded separately. We
  do **not** own the boot chain — we hot-load our bitstream into RedPitaya's running ecosystem
  (**version 2.07-3afd5c148, Build 48, kernel branch-redpitaya-v2024.1** `[recalled]`).
- **Bitstream → fabric.** `/sys/class/fpga_manager/fpga0`: write `0` to `flags`, write the firmware
  filename (relative to `/lib/firmware`) to `firmware`, read `state` (want `operating`).
- **★ THE BIG ONE — PS FCLK frequencies are set by the BOOT configuration (FSBL / device tree),
  NOT by your bitstream.** Your block design's `CONFIG.PCW_FPGA<n>_PERIPHERAL_FREQMHZ` is
  *documentation plus what static timing analyses* — it does not reconfigure a running PS. Measured
  on this board `[recalled — read from `/sys/kernel/debug/clk/fclk*/clk_rate`]`:

  | clock | actual | what our BD asked for |
  |---|---|---|
  | `fclk0` | 124 999 999 (125 MHz) | 125 MHz ✓ |
  | `fclk1` | **249 999 998 (250 MHz)** | 200 MHz ✗ |
  | `fclk2` | 50 000 000 | — |
  | `fclk3` | **199 999 998 (200 MHz)** | — |

  We wired `IDELAYCTRL.REFCLK` to `FCLK_CLK1` believing the 200 MHz request took effect. It ran at
  250 MHz — outside IDELAYCTRL's valid range — so `RDY` never asserted, the IDELAYE2 taps never
  calibrated, and every ADC sample read exactly 0. **Check the live rates on the target:**
  ```
  cat /sys/kernel/debug/clk/fclk0/clk_rate   # …fclk1, fclk2, fclk3
  ```
  RedPitaya's own design uses `fclk[3]` for IDELAYCTRL, which is exactly the 200 MHz one.
- **Device tree / overlay.** `mkoverlay.sh <ver>` applies a `.dtbo`; it refuses if an overlay is
  already live. Bitstreams live at `/opt/redpitaya/fpga/<model>/<ver>/fpga.bit.bin` (already
  byte-swapped by the vendor — useful as a known-good reference load) `[recalled]`.
- **Vendor tooling worth knowing** `C:redpitaya`: `/opt/redpitaya/bin/` has `profiles` (`-i` model
  id, `-f` fpga dir name), `rp_power_on` (`-P` power, `-C2` ADC config for 65-16), `acquire`,
  `generate`, `monitor`, `fpgautil`. **`generate` + `acquire` under the vendor bitstream is the
  known-good reference test** — see §05.

## IP core management
Vendor IP (`processing_system7`, `axi_interconnect`, `proc_sys_reset`, `blk_mem_gen`,
`axi_bram_ctrl`) is **not** committed. The block design is regenerated from
`create_block_design.tcl` (292 lines `[verified-run]`) on every build, and
`fpga/board_a/vivado/` is git-ignored. **This is the right call** `G` — the Tcl is diffable and
reviewable; a committed `.bd`/`.xci` tree is neither. Cost: the BD rebuilds every run (~1–2 min).

## Known-good combination
Vivado 2025.2.1 + Icarus 11.0 + Python 3.9.5 + RedPitaya ecosystem 2.07 → synthesises, implements,
generates a bitstream that loads and runs. `[verified-artifact]`

**Known-bad sensitivity:** none *between tool versions* observed (single toolchain version
throughout). The sensitivities that bit were all **tool-vs-reality**: BD property vs live PS clock;
XDC constraint vs actual synthesized cell names; RTL attribute vs where the buffer is actually
inserted. Version pinning would not have caught any of them.

---

FILE: 03_tools_inventory
========================

## Summary table

| path | purpose | rating | status |
|---|---|---|---|
| `fpga/board_a/elaborate.sh` | Icarus smoke-elaboration of the composed top; the cheap gate | `G` | alive |
| `fpga/board_a/sim_xil_stubs.v` | Behavioural stubs for 11 Xilinx hard macros so Icarus can elaborate real vendor RTL | `C:vivado` | alive |
| `fpga/board_a/sim_primitives.v` | ODDR stub (pre-existing, extended) | `C:vivado` | alive |
| `scripts/bit2bin.py` | Vivado `.bit` → byte-swapped `.bin` for the Zynq FPGA manager, with sync-word self-check | `C:zynq` | alive |
| `scripts/adc_reconfig.sh` | 3-step ADC SPI handoff: vendor bitstream → `rp_power_on -C2` → ours | `C:redpitaya` | alive, **uncommitted** |
| `scripts/deploy_board_a.sh` | Host-side one-liner: convert → scp → run the handoff | `C:zynq` | alive |
| `fpga/board_a/adc_diag.py` | Reads the diagnostic registers, decodes to **one named failure case** | `G` (pattern) | alive |
| `fpga/board_a/bringup_loopback.py` | Loopback test with four *shape* checks, not just "number went up" | `G` (pattern) | alive |
| `regspec/gen_all.py` | Shim onto the framework register generator; defaults `--outdir` per board | `C:` framework | alive |
| `fpga/board_a/board_a_timing.xdc` | **Implementation-only** constraints (PS clocks don't exist at synth) | `C:vivado` | alive |
| `fpga/board_a/build.tcl`, `create_project.tcl`, `create_block_design.tcl` | Headless build entry points | `C:vivado` | alive |
| scratch `q_clocks.tcl`, `q_cells.tcl`, `q_pll.tcl`, `q_pll2.tcl` | Query the **routed checkpoint** for real clock/cell names and connectivity | `C:vivado` | **not in repo** |
| scratch `build_a.tcl` | Early build driver, superseded by the committed `build.tcl` | `P` | dead |
| scratch `mem_check.py`, `mem_scan.py`, `mem_loopback.py` | Ad-hoc `/dev/mem` pokes, superseded by `adc_diag.py` | `P` | dead |
| `red-pitiya-feedback-controller/rtl/io/adc_deserial_ll.v` | Our from-scratch serial-ADC deserializer | `P` | **dead — deleted** |

## Per-tool detail (the ones worth carrying)

### `scripts/bit2bin.py` — `C:zynq`, 23 lines `[verified-artifact]`
- **Interface:** `python scripts/bit2bin.py <in.bit> <out.bin>`
- **What it does:** parses the `.bit` TLV header (a length-prefixed magic, then key/len16/data
  fields `a`–`d`, then key `e` + a **32-bit** length + the raw bitstream), then byte-swaps each
  32-bit word of the payload.
- **Self-check (the important part):** asserts the `e` field is where expected, and prints whether
  the byte-swapped sync word `66 55 99 aa` appears in the first 200 bytes. A conversion tool that
  cannot tell you it produced garbage is worse than none.
- **Limitation:** silently assumes exactly four header fields before `e`.

### `fpga/board_a/adc_diag.py` — the highest-value tool I built, `G` as a *pattern*
- **Interface:** run on the board, `python3 adc_diag.py`. No args.
- **What it does:** `mmap`s `/dev/mem` at `0x40000000`, drives a test tone, reads four diagnostic
  registers, and **decodes the bit pattern into exactly one named case** (A: PLL never locks, B:
  IDELAYCTRL never ready, C: reset stuck, D: word clock not running, E: frame never aligns,
  F: words constant, or HEALTHY) — each with its specific next action.
- **Two design details that mattered** `G`:
  - `adc_valid_count` is free-running and wraps every ~68.7 s at 62.5 MS/s, so it takes **two reads
    and differences them**. A single absolute read of a free-running counter is uninterpretable.
  - The verdict text distinguishes *"no ADC data at all"* from *"data arriving but mis-aligned"* and
    lists causes **in order**, because the register-level symptom is identical across six faults.
- **Known limitation, stated honestly:** it proves alignment *activity*, not *correctness*. A
  lane-swapped or bit-rotated capture that still passes the deserializer's `8'hFF`/`8'h00` frame
  test reads **identically to a healthy link**.

### `fpga/board_a/bringup_loopback.py` — `G` as a pattern
Four checks, deliberately not one:
1. **rises** — magnitude grows with drive (necessary, wholly insufficient);
2. **linear** — `mag/amp` ratio spread < 20 % (a lock-in is a coherent *projection*, so it is linear
   in amplitude; a power-like or saturating response is not);
3. **coherent** — doubling `gate_cycles` doubles magnitude (coherent = ×2, noise = ×1.4, latched
   constant = ×1.0). **This one discriminates signal from artifact better than anything else.**
4. **phase-stable** — circular concentration `r > 0.95` over 8 reads of the (I,Q) vector, since the
   loopback delay is fixed. Uses `atan2` + mean resultant length so the ±π wrap cannot fake a fail.

**The generalizable rule `G`:** *"the number went up"* is not evidence. Test the **shape** the
physics demands — linearity, integration scaling, phase stability — because DC offsets, stuck buses
and bit-rotated words all make numbers go up.

### The routed-checkpoint query scripts — **not in repo, worth canonizing** `C:vivado`
These were my highest-leverage debugging tools and they are sitting in scratch space. Pattern:
```tcl
open_checkpoint {.../impl_1/system_wrapper_routed.dcp}
# 1. what clocks actually exist, and at what period the TOOL thinks they run
foreach c [get_clocks] {
  puts [format "%-24s period=%s src=%s" [get_property NAME $c] \
        [get_property PERIOD $c] [get_property SOURCE_PINS $c]]
}
# 2. do my XDC cell patterns match anything AT ALL?
puts [llength [get_cells -hier -filter {NAME =~ *u_adc_fe/wc_buf?_reg[*]}]]
# 3. what actually drives this pin, after flattening
set cin [get_pins -of_objects [get_cells -hier -filter {REF_NAME == PLLE2_ADV}] \
         -filter {REF_PIN_NAME == CLKIN1}]
puts [get_property NAME [all_fanin -to $cin -flat -startpoints_only]]
exit
```
- **`all_fanin -flat -startpoints_only` is the tool that settles "is this actually connected?"**
  Hierarchical net queries return empty after flattening and will mislead you into thinking a net
  has no driver. I nearly mis-diagnosed exactly that.
- `get_cells` returning **0** for an XDC pattern is how you discover a constraint is a no-op.
- Cost: ~90 s to open a checkpoint — 20× cheaper than a rebuild, and it answers questions a rebuild
  cannot.

### Dead: `adc_deserial_ll.v` — the from-scratch deserializer
Written before I read the vendor source. It assumed the ADC free-runs, and its top-level even looped
the ADC's own returned clock back as the ADC's *input* clock (`assign adc_dclk_o = adc_dclk_i`).
Deleted and replaced by vendored RedPitaya RTL. **Cost: a full work package plus several build
cycles.** The lesson is in §06 #1.

---

FILE: 04_kernel
===============

## The conventions (what a generator must reproduce)

**Build invocation `G`.** Every stage is a **single command that exits non-zero on failure and
prints a one-line verdict**. No stage requires a GUI, a waveform viewer, or human eyeballing to
decide pass/fail. Three tiers:
```
python regspec/gen_all.py regspec/specs/<board>.yaml --check   # codegen drift    (<2 s)
bash   fpga/<board>/elaborate.sh                               # composition      (~5 s)
vivado.bat -mode batch -nojournal -nolog -source fpga/<board>/build.tcl   # full   (~25 min)
```

**Testbench structure `G`.** Self-checking, text-verdict, no waveforms. A test passes iff its stdout
contains `PASS` and does **not** contain `FAIL` `[verified-artifact — run_sims.sh header]`. The
runner aggregates and exits non-zero on any failure. Concretely, the framework's runner declares
tests as one line each:
```bash
run tb_lock_in    ""       "$ROOT/build"  rtl/tb/tb_lock_in.v      rtl/measurement/lock_in.v
run tb_sync_io    "-DSIM"  "$ROOT"        rtl/tb/tb_sync_io.v      rtl/infra/sync_io.v
run tb_freq_counter "$ADCFS_DEF" "$ROOT"  rtl/tb/tb_freq_counter.v rtl/measurement/freq_counter.v
# ... 17 testbenches total  [verified-run: ls rtl/tb/]
echo "== $pass passed, $fail failed =="
if [ $fail -ne 0 ]; then echo "failed:$failed_list"; exit 1; fi
```
Note `-DSIM` per-test and a threaded `-DADC_FS=` define — **parameterizing sample rate through the
simulator** so the same RTL is tested at 125 MS/s and 62.5 MS/s. Only testbenches whose stimulus is
valid at the reduced rate get the define; the rest keep their every-cycle assumptions. That
selectivity is documented inline, which is why it is safe.

**Fixed-point verification `C:dsp`.** Gains are `Q4.12` signed; SI units at the driver boundary;
axis order `[x,y,z,spin]`. Comparison against the numeric reference is **bit-exact** where a golden
model exists — the PID pipelining change was accepted specifically because `tb_pid_controller`'s
per-pulse trace was *unchanged* ("values are bit-identical") `[verified-artifact — DECISIONS.md]`.
Bit-exactness is the right bar for a *refactor*; tolerance comparison would have let a real
regression through.

**Register map as single source of truth `G`.** `regspec/specs/<board>.yaml` generates three
artifacts (RTL slave, Python host module, Markdown table). Never hand-edit the outputs; `--check`
regenerates and diffs, so drift is a build failure. Offsets are **auto-allocated by the generator**;
names/access/fields are the frozen contract. Adding read-only diagnostics was therefore a spec edit
plus regenerate, not a hand patch — and the reviewer verified the generated files matched generator
output rather than trusting the report.

**Reset and CDC conventions `G`.** Two clock domains per board (ADC/demod at a valid-strobe rate,
fabric/DAC at 125 MHz) and **exactly one CDC, at the measurement-to-control handoff**. First
synchroniser stages carry `(* ASYNC_REG = "TRUE" *)` and are false-pathed by name. Buses are never
bit-wise synchronised — the discipline is **stable data + synchronised strobe**, or a toggle plus
ping-pong buffer when the source qualifies data with a level rather than a pulse.

**Traceability `G` — a gap I did not close.** There is no git hash in a readable register. There
*is* a `magic` register (`0xdeadbeef`) proving the bitstream is ours and the fabric clock is alive,
but nothing distinguishes *which build* is loaded. Across eight deploy cycles and three bit-identical
builds, I twice had to compare timing numbers to six decimal places to infer whether the bitstream
had actually changed. **A `build_id` register holding the short git hash is cheap and would have
paid for itself immediately.**

**Directory layout `P`/`C:`**
```
regspec/specs/     board_a.yaml, board_b.yaml     - codegen source of truth
fpga/board_a/      top + BD Tcl + XDC + generated regs + bring-up scripts
fpga/board_a/rp_adc/   VENDORED vendor RTL, byte-identical to upstream
scripts/           host-side deploy + on-board bring-up
docs/              SCOPE / ARCHITECTURE / INTERFACES (frozen) / PLAN / STATUS / DECISIONS
red-pitiya-feedback-controller/   framework submodule (reused RTL + regspec engine)
```

**Vendoring discipline `G` — this one earned its keep.** Third-party RTL is copied
**byte-identical** except a 5-line provenance header, into a dedicated directory, and an adversarial
review step diffs it against the reference. When a deviation became unavoidable (one synthesis
attribute), the rule was not silently broken — the file header gained a block stating *what*
changed, *why*, *what was tried first and failed*, and **"if this file is ever re-vendored, THIS
ATTRIBUTE MUST BE RE-APPLIED or the ADC silently stops capturing."** A silent deviation is a
landmine; a loud one is engineering.

## Exemplar 1 — the composition gate, `fpga/board_a/elaborate.sh` `[verified-artifact]`

```bash
#!/usr/bin/env bash
# Smoke-elaborate the composed top with Icarus. Proves the composition wires up -
# port/width mismatches across all sources - which per-module testbenches cannot catch.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="${HERE}/build"
RTL=".../red-pitiya-feedback-controller/rtl"

rm -rf "${BUILD}"; mkdir -p "${BUILD}/src"
# $readmemh init files must sit where the DUT expects them, at BOTH paths it may use.
cp "${RTL}/dsp/sine_lut.mem" "${BUILD}/sine_lut.mem"
cp "${RTL}/dsp/sine_lut.mem" "${BUILD}/src/sine_lut.mem"

SRCS=(
    "${HERE}/board_a_top.v"  "${HERE}/board_a_regs.v"          # ours + GENERATED
    "${HERE}/sim_primitives.v"  "${HERE}/sim_xil_stubs.v"      # sim-only, NEVER in Vivado
    "${HERE}/adc_frontend_ll.v"
    "${HERE}/rp_adc/adc366x_top.sv" "${HERE}/rp_adc/red_pitaya_pll_ll.sv" "${HERE}/rp_adc/sync.v"
    -- ...elided: 8 framework RTL paths (io/measurement/feedback/dsp/infra)
)
echo "=== iverilog smoke-elaboration: board_a_top ==="
( cd "${BUILD}" && iverilog -g2012 -DSIM -DZ20_LL -s board_a_top \
    -o "${BUILD}/board_a_top.vvp" "${SRCS[@]}" )
echo "PASS: board_a_top elaborated cleanly -> ${BUILD}/board_a_top.vvp"
```
**Why it is exemplary:** it binds the *real* deserializer and PLL — only Xilinx hard macros are
stubbed — and the header says so explicitly, so nobody can mistake a green elaboration for "the
front-end is simulated." The `-DZ20_LL` define is mirrored by `set_property verilog_define {Z20_LL}`
in `create_project.tcl` so sim and synthesis see the same source. **Two places that must agree is a
latent drift bug** — worth generating from one variable.

## Exemplar 2 — constraint scoping, `fpga/board_a/board_a_timing.xdc` `[verified-artifact]`

The pattern that fixed a whole class of silent failure `C:vivado`:

```tcl
# IMPLEMENTATION ONLY. Every constraint here references a clock created by the block
# design's PS7 (clk_fpga_0 / clk_fpga_3) or a cell inside it. Those DO NOT EXIST while
# SYNTHESIS reads the constraint set, so when these lived in board_a.xdc Vivado emitted
#     CRITICAL WARNING [Vivado 12-4739] set_clock_groups: No valid object(s) found
#     WARNING          [Vivado 12-627]  No clocks matched 'clk_fpga_0'
# and applied NOTHING - silently. The async clock groups had therefore never taken effect
# in ANY build, including ones whose WNS we accepted as evidence.
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks clk_fpga_0] \
    -group [get_clocks -include_generated_clocks clk_fpga_3] \
    -group [get_clocks -include_generated_clocks dac_clk] \
    -group [get_clocks -include_generated_clocks adc_dclk]

# Destination is a CLOCK, not a cell list: the adc_a/adc_b capture registers are absorbed
# during optimisation and match NO cell-name pattern (verified on the routed checkpoint -
# 0 hits for *u_adc_fe/adc_?_reg*, while wc_buf?_reg matched 64).
set_max_delay -datapath_only 8.000 \
    -from [get_cells -hierarchical -filter {NAME =~ *u_adc_fe/wc_buf?_reg[*]}] \
    -to   [get_clocks clk_fpga_0]

set_false_path -to [get_cells -hierarchical -filter {NAME =~ *u_adc_fe/tog_s1_reg}]
```
registered in `create_project.tcl` as:
```tcl
add_files -fileset constrs_1 $timing_xdc
set_property USED_IN_SYNTHESIS false [get_files $timing_xdc]
set_property PROCESSING_ORDER LATE   [get_files $timing_xdc]
```
**Rules extracted `C:vivado`:** (a) pin constraints in the synthesis XDC, **timing exceptions
referencing BD/PS objects in an implementation-only XDC**; (b) prefer `-to [get_clocks ...]` over
cell patterns for CDC endpoints, because optimisation renames and absorbs registers; (c) `foreach`
is **not supported in `.xdc`** (`Designutils 20-1307`) — unroll it, or put the loop in a real `.tcl`.

## Exemplar 3 — diagnostic-register decode, `fpga/board_a/adc_diag.py` `[verified-artifact]`

```python
st = rd(R_STATUS)
pll, rdy, en, dv, tog = (st>>0)&1, (st>>1)&1, (st>>2)&1, (st>>3)&1, (st>>4)&1
# free-running counter wraps ~68.7 s at 62.5 MS/s -> DIFFERENCE two reads, never read once
v0 = rd(R_VCOUNT); time.sleep(0.20); v1 = rd(R_VCOUNT)
dv_rate = ((v1 - v0) & 0xffffffff) / 0.20
churn = (rd(R_FRAME) >> 20) & 0xff

if   not pll: print("A. PLL NEVER LOCKS  -> check the oscillator input and its constraint")
elif not rdy: print("B. IDELAYCTRL NEVER READY -> REFCLK wrong/absent; "
                    "cat /sys/kernel/debug/clk/fclk3/clk_rate  (must be ~200e6)")
elif not en:  print("C. adc_en NEVER ASSERTS -> rst_n stuck asserted")
elif dv_rate > 1e6:  print("HEALTHY / or words constant - check a_changed")
elif churn:   print("E. FRAME NEVER ALIGNS but the word clock RUNS -> ADC output format wrong; "
                    "did scripts/adc_reconfig.sh run?")
else:         print("D. WORD CLOCK NOT RUNNING -> no DCO returns; is ADDCLKIN leaving the FPGA?")
```
**Why it is exemplary `G`:** the *ordering* encodes the dependency chain, so exactly one case fires
and it is the **earliest** broken link. The `churn == 0` vs `churn == 0xFF` split — "never started"
vs "searching forever" — is the discrimination a magnitude register can never give you, and it is
what localized the final fault. Build this **before** the third failed bring-up cycle, not after.

## Blank template — new module + testbench `G`

```verilog
// <name>.v - <one line: what it computes, in what clock domain>
// Contract: <which INTERFACES section, if any>. Reset: synchronous, active-low rst_n.
module <name> #(
    parameter integer WIDTH = 16          // parameters, not magic numbers
) (
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire                     in_valid,   // strobe convention: 1-cycle pulse
    input  wire signed [WIDTH-1:0]  in_data,
    output reg                      out_valid,
    output reg  signed [WIDTH-1:0]  out_data
);
    always @(posedge clk) begin
        if (!rst_n) begin out_valid <= 1'b0; out_data <= {WIDTH{1'b0}}; end
        else begin out_valid <= in_valid; if (in_valid) out_data <= /* ... */ ; end
    end
endmodule
```
```verilog
// tb_<name>.v - self-checking. Prints exactly one PASS or FAIL line per check.
`timescale 1ns/1ps
module tb_<name>;
    integer errors = 0;
    task check(input [127:0] what, input signed [31:0] got, exp);
        begin if (got !== exp) begin
            $display("FAIL: %0s got=%0d exp=%0d", what, got, exp); errors = errors + 1;
        end end
    endtask
    // -- ...elided: clock gen, DUT instance, stimulus (golden vectors or a reference model)
    initial begin
        // ... drive stimulus, call check() ...
        if (errors == 0) $display("PASS: tb_<name> (%0d checks)", n_checks);
        else             $display("FAIL: tb_<name> - %0d errors", errors);
        $finish;
    end
endmodule
```
Register it in the runner with one line; the runner's PASS/FAIL grep does the rest.

## Blank template — new bring-up/task tool `G`

```python
#!/usr/bin/env python3
"""<tool>.py - <what question on hardware does this answer?>

Prereq: <exact preceding step, e.g. scripts/adc_reconfig.sh must have run>
Run:    python3 <tool>.py            (on the board; needs /dev/mem)
"""
import mmap, os, struct, time
f = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(f, 4096, offset=0x40000000)
rd = lambda o: struct.unpack("<I", m[o:o+4])[0]
wr = lambda o, v: m.__setitem__(slice(o, o+4), struct.pack("<I", v & 0xffffffff))

assert rd(0x04) == 0xDEADBEEF, "bridge sanity failed - is our bitstream loaded?"
# ... drive stimulus, read, then DECODE to a named verdict + the next action.
# Never print a raw number as the conclusion; print what it MEANS and what to do.
```

## Requirements a generated artifact must satisfy (as actually practiced)
1. **Headless** — no GUI, no waveform viewer in the pass/fail path.
2. **Exits non-zero on failure**, and prints a one-line human verdict.
3. **Carries an acceptance check that can actually fail** — a check that cannot fail is decoration.
   (`bit2bin.py` asserting the sync word; `--check` regenerating and diffing.)
4. **Deterministic** — same inputs, same verdict. (Violated in practice by placement luck; see 06.)
5. **States its prerequisite** in the docstring, because bring-up order is load-bearing.
6. Exact versions: Vivado 2025.2.1, Icarus 11.0, Python 3.9.5, PyYAML + numpy + pytest for regspec
   and host tests. No licence server needed for `xc7z020`.

---

FILE: 05_domain_knowledge
=========================

## Simulation strategy
Two tiers, both Icarus, both text-verdict. **Unit** testbenches per module (17 in the framework
`[verified-run]`), plus **integration** testbenches (`tb_lane_datapath`, `tb_lane_closed_loop`) that
compose several modules. Above that there is **no** system simulation — the composed board top is
only *elaborated*, never simulated. That was a deliberate cost trade, and it is precisely where the
hardware bugs lived.

**Stimulus choice.** Physics-shaped: drive a tone at a known tuning word and assert the measured
quantity matches the commanded one. For the closed-loop tb, assert convergence counts
(`converged 1000/1000/999` `[verified-artifact — DECISIONS.md]`) plus saturation and anti-windup
behaviour.

**What simulation structurally could not show me — all six hardware faults.** Every one lived in
territory simulation does not model: pin direction and polarity, an external device's power-on
configuration, a PS clock set by someone else's bootloader, a synthesis-inserted global buffer, and
constraints that were never applied. **Not one would have been caught by a better testbench.** This
is the central asymmetry of FPGA work versus software: passing tests told me almost nothing about
the thing that was broken.

## Fixed-point and DSP
Gains `Q4.12` signed; records little-endian with `sample_count` MSB as a sync flag. The lock-in
magnitude path is `acc -> abs -> alpha-max-beta-min -> amplitude`; it had **never been
hardware-timing-closed** before (the 125-14 product used the frequency counter instead), so its
-5.19 ns violation was a genuine new finding, fixed by a 4-stage pipeline with bit-identical values.

**Latency accounting `C:feedback-controller`.** The PID pipelining raised output latency from 3 to 4
fabric clocks (+8 ns). The budget argument that made it acceptable, and which I would demand of any
such change: the CoM loop updates once per gate (~10 kSa/s = one update per >1.25 M fabric clocks)
against a ~100 Hz control bandwidth, so +8 ns is ~1e-6 of the update period. **Also checked: is it a
contract change?** No — `INTERFACES.md` pins the PID *register values*, not pipeline depth.
`[verified-artifact — DECISIONS.md 2026-07-20]`

## Timing closure
- **Real constraint authoring** is in 04 Exemplar 2. The three fixes that mattered:
  implementation-only scoping for BD/PS objects; `-to [get_clocks]` instead of cell patterns; and
  unrolling `foreach`.
- **Multicycle discipline `G` — I was tempted twice and the answer differed:**
  - **Legitimate:** the lock-in mixer path. `adc_stb` genuinely gates the accumulators every other
    cycle, so `set_multicycle_path 2 -setup / 1 -hold` states a *true* fact. Likewise a multicycle
    *from* quasi-static config registers (`gate_cycles_com`), which change only via AXI writes.
  - **Rejected:** the PID integrator path. It *looks* like a textbook candidate — the PID updates
    only on a new measurement at ~10-20 kHz — but the RTL launches `i_increment_s2` on `valid_s1`
    and captures `integrator_state` on `valid_s2`, **the very next clock**. The data genuinely spans
    one period. A multicycle there closes timing by asserting a falsehood and corrupts the
    integrator on silicon, in a way no bench test would obviously trace back to a constraint.
  **The rule:** a multicycle is a *claim about when data is launched and captured*. Verify it in the
  RTL — find the two flops and count the cycles between them — never infer it from how often the
  block "logically" updates. When the claim is false, the fix is to pipeline.
- **How failures were diagnosed:** open the routed checkpoint and query it (03). `report_timing`
  gives source/destination/logic-levels; 16 logic levels with 13 CARRY4 says "wide adder + compare
  chain," which names the fix (pipeline) without guessing.
- **Placement nondeterminism `G`:** the same RTL closed at **+0.292 ns** on one build and
  **-0.066 ns** on the next with no source change. A design that only closes via `phys_opt_design`
  has no real margin. Treat a near-zero WNS as *unclosed* and fix it structurally.

## CDC strategy
One CDC by design, at measurement-to-control. The vendored deserializer emits data in a **BUFR /4
word clock** (derived from the ADC's returned DCO) while our fabric runs on **PS `FCLK_CLK0`** —
different sources, genuinely asynchronous. Neither the implementer nor the adversarial reviewer
flagged it initially, because both were checking *fidelity to the vendor reference* — and the vendor
has no such split (they run their fabric on the ADC clock). **Fidelity to a reference is not
correctness in a design that deviates from it `G`.**

Two implementation subtleties worth transmitting `G`:
- **The qualifier was a LEVEL, not a pulse.** `adc_dv_o` is high for as long as the frame stays
  aligned. Synchronising and edge-detecting it (my first instruction) would have produced one pulse
  per *alignment event*, not per sample — a dead datapath that still elaborates cleanly. Fixed by
  generating a **toggle** in the source domain, one flip per word.
- **A single holding register does not close the timing argument.** A 3-deep synchroniser puts the
  capture edge up to ~24 ns after launch while a single buffer is rewritten at 16 ns — it would tear
  exactly what the CDC was meant to protect. Fixed with **ping-pong buffers**, the completed buffer
  indexed by the *old* toggle value.

## Hardware bring-up and debug
**Instruments used:** on-chip diagnostic registers (built for this); `/dev/mem` `mmap` from Python
over SSH; the vendor's own `generate`/`acquire` utilities under the vendor bitstream; the routed
checkpoint as a static instrument. **No ILA and no oscilloscope.** The absence of a scope is the
reason the session ended unresolved — see 06 #4.

**The bring-up checklist as practiced `C:redpitaya`/`C:zynq`:**
1. Load the **vendor's** known-good bitstream and prove the *hardware* works (`generate 1 1.0 1000
   sine` then `acquire 16 1024` gives a clean +/-15855-count sine on both channels, noise floor
   +/-50). This separates "our RTL" from "the board" in 30 seconds and is the standing go/no-go.
2. Run the config handoff (`scripts/adc_reconfig.sh`), load ours, check `fpga0 = operating`.
3. `magic == 0xdeadbeef` — proves AXI + fabric clock.
4. Scratch register round-trips — proves read *and* write paths.
5. `adc_diag.py` — names the earliest broken link in the ADC chain.
6. `bringup_loopback.py` — four *shape* checks on the physics.

**How a sim-passing/hardware-failing defect was localized.** The symptom was constant: every ADC
sample read exactly `0`. Six independent faults produce that identical observation:

| # | fault | how it was found |
|---|---|---|
| 1 | `adc_rst_o` held the ADC in reset — the pin is **active-HIGH**; our comment claimed active-low | reading the vendor top (`red_pitaya_top_ll.sv:349` drives `1'b0` on working silicon) |
| 2 | ADDCLKIN never generated — the top looped the ADC's returned DCO back as its own input clock | reading the vendor top |
| 3 | ADC SPI config never applied; the SPI master lives in the vendor's `v0.94` overlay, at our own register base | reading the board's init tooling (`rp_power_on` strings, `ADC3663-65.xml`) |
| 4 | IDELAYCTRL fed 250 MHz because **PS FCLK rates are boot-set, not bitstream-set** | measuring `/sys/kernel/debug/clk/fclk*/clk_rate` |
| 5 | four constraints silently applying nothing (incl. the CDC bus entirely unconstrained) | reading the *warnings* in the build log |
| 6 | board clock-generator pins (`clk_sel_o`/`pll_hi_o`/`pll_lo_o`, V17/U17/V15) absent from our top | **the diagnostic registers** (`pll_locked=0` while `idelay_ready=1`) |

**The generalizable lesson `G`:** when N faults share one symptom, fixing them serially costs N full
build cycles and each fix is validated only by the *absence* of a symptom that N-1 other bugs also
produce. **Build observability that distinguishes the causes before you fix the third one.**

## Host interface
`/dev/mem` `mmap` at `0x40000000`, 4 kB window, little-endian 32-bit. Register map generated from
YAML into both RTL and a Python module, so host and gateware cannot drift (`--check` in CI).
`BoardSession(ip, regs)` from the framework host package wraps it; note its method is `write`, not
`write_reg` — the frozen section-4 doc describes an API that does not exist as written, an
unreconciled contract-vs-reality gap I flagged and did not close `[recalled]`.

## Deployment and what protects the experiment
`scripts/deploy_board_a.sh` runs convert, scp, three-step handoff, FPGA-manager load. **Rollback is
trivial and was used constantly:** re-load the vendor bitstream from
`/opt/redpitaya/fpga/z20_125_ll/v0.94/fpga.bit.bin` and the board returns to a known-good state.
**Keeping a vendor-provided known-good bitstream on the target is the single cheapest safety net in
this class of work `C:redpitaya`/`G`** — it is both the rollback path *and* the reference instrument.

At this phase nothing protects a *live experiment*, because there is no trapped particle yet. Once
there is, the irreversible edge moves and the gate structure must move with it — see 07.

## The blind-instrument table (what each gate structurally cannot see)

| gate | what it proves | **structurally blind to** |
|---|---|---|
| `gen_all.py --check` | generated files match the spec | whether the *spec* describes what the hardware needs; whether the register is wired to anything |
| `iverilog` elaboration | composition wires up; no port/width mismatch | all timing; real primitive behaviour (**the stubs are fiction by construction**); constraints; pin assignment; anything about the physical device |
| unit testbench | one module's logic vs its author's expectation | composition; CDC; real clock rates; whether the module is *instantiated*; the author's misconception being encoded in both DUT and test |
| integration tb (`tb_lane_*`) | several modules agree at their interfaces | the platform: PS, IO buffers, external devices, boot state |
| **synthesis warnings** | RTL is synthesizable | that a **CRITICAL WARNING is not an error** — a constraint matching nothing is a warning and the build succeeds |
| **STA `WNS`/`WHS`** | paths the tool was *told about* meet timing | **constraints that were never applied** (matched nothing, so those paths are simply unanalysed); whether declared clock periods match silicon; external device timing; pulse-width violations |
| **`WPWS`/pulse width** | clocks respect primitive min-period | this is the one that caught the over-clocked BUFG — and it is *not* in the number most people quote as "timing clean" |
| the *wrong* timing report | — | `_routed.rpt` predates post-route phys_opt: it showed 4 violated paths already fixed. **Read `_postroute_physopted.rpt`.** Quoting the wrong file is wrong in both directions |
| DRC | pin/IO legality | logical correctness; whether a pin is an input on the real board (`UCIO`/`NSTD` will not tell you a clock input is being driven as an output) |
| bitstream loads, `fpga0 = operating` | the FPGA accepted a validly-formatted bitstream | **everything functional.** `operating` is a formatting check, not a design check |
| `magic == 0xdeadbeef` | AXI path + fabric clock alive | every other clock domain; all datapath |
| `buffer_write_count` incrementing | the measurement pipeline runs and emits records | **whether the data is all zeros** — the lock-in integrates zeros perfectly happily, at full rate |
| `meas_mag` rises with drive | *something* responds | which of 6+ causes; DC offsets, stuck buses and bit-rotated words all make numbers rise |
| loopback *shape* checks (linear / coherent / phase-stable) | the response has the form the physics demands | absolute calibration; channel swap (both channels behave identically in a symmetric loopback) |
| vendor known-good reference load | the board, ADC, cabling and config are good | **our RTL entirely** — that is the point, and why it is a *separator*, not a test |
| `adc_diag` registers | alignment **activity**, and the earliest broken link | alignment **correctness** — a lane-swapped or bit-rotated capture that still passes the `8'hFF`/`8'h00` frame test reads *identically to healthy* |
| adversarial subagent review | fidelity to a stated reference; internal consistency | correctness where the design *deviates* from the reference (it missed the unsynchronised CDC for exactly this reason); anything requiring hardware |
| **any of the above** | — | that the edit you believe you made is actually in the artifact (four silent no-ops this session) |

---

FILE: 06_gotchas
================

Ranked by cost, where cost includes **time spent believing something false**.

### 1. Rebuilding the serial-ADC front-end from scratch when the vendor shipped working RTL for this exact board `G`
The framework had a hand-written `adc_deserial_ll.v`. It assumed the ADC free-runs, and the board top
even contained `assign adc_dclk_o = adc_dclk_i` — looping the ADC's own returned clock back as its
*input* clock, so the ADC was never given a reference and never serialized. RedPitaya's own
`red_pitaya_top_ll.sv` + `adc366x_top.sv` + `red_pitaya_pll_ll.sv` were public and runnable the whole
time; once vendored, they audited clean line-by-line (lane order, inversion mask `5'h8`, IDELAY taps,
PLL divides, all 14 package pins).
**Cost:** an entire work package, several build cycles, and it *authored* the two worst bugs.
**Avoided by:** when the vendor ships a working design for your exact board, **acquire and vendor it
before writing a line**. Your from-scratch version is the fallback, not the default. Reading their
source also settled `adc_rst_o` polarity, which no amount of reasoning about "reset" would have.

### 2. `WNS >= 0` accepted as "timing clean" while four constraints were silently doing nothing `G`
Across every Board A build up to the end of the session, `set_clock_groups` referencing
`clk_fpga_0`/`clk_fpga_1` matched **nothing** (the PS7 clocks do not exist when synthesis reads the
XDC) and was discarded with only a `CRITICAL WARNING [Vivado 12-4739]` + `WARNING [Vivado 12-627]`.
The build succeeded. Also silently no-op: `set_max_delay -to [get_cells …adc_?_reg[*]]` (0 matching
cells after optimisation absorbed those registers) — so the **measurement CDC data bus was entirely
unconstrained** while timing reported green — and all 20 lane `set_input_delay` constraints, skipped
because `foreach` is unsupported in `.xdc` (`Designutils 20-1307`).
**Cost:** every timing number quoted before this was partly meaningless, and a real bug (#3 below)
hid behind the green.
**Avoided by:** an explicit, greppable **constraint-application audit** in the build gate:
```bash
grep -E "12-4739|12-627|20-1307|No valid object|No clocks matched" build.log && exit 1
```
plus `report_exceptions` to confirm each exception actually applied. **A CRITICAL WARNING in Vivado
is not an error and will not fail your build.**

### 3. Four edits that reported success and changed nothing `G`
This is its own category because each costs a full build cycle to discover.
- **CRLF multi-line replace.** Repo files are CRLF on disk; a Python `str.replace` with `\n` in the
  search string silently matches nothing, returns the string unchanged, and the script writes it back
  and exits 0. Caused a failed Vivado BD run (`BD 41-701`) because a `set_property -dict` block I
  believed I had edited was untouched. Single-line replaces matched fine, which disguised it.
- **`(* CLOCK_BUFFER_TYPE = "NONE" *)` on the receiving wire** — the BUFG is inserted *inside* the
  vendored PLL module, so the attribute was on the wrong side of the hierarchy boundary. No effect,
  no warning.
- **`set_property CLOCK_BUFFER_TYPE NONE [get_nets …]` in XDC** — applied nothing, emitted no
  warning, produced a **bit-identical design** (same WNS/WHS to six decimal places).
- **The same attribute on the vendored module's output port** — also no effect.
**Cost:** ~3 build cycles (~75 min) plus false confidence each time.
**Avoided by:** *verify every edit against the artifact, never against the tool's exit code.*
`git diff` / `grep` the file; `grep` the netlist or report for the thing you expect to be gone. And
note the corollary I only learned late: **a bit-identical output is evidence your change did not
land** — comparing WNS to six decimals is a legitimate change-detector.

### 4. Using a 25-minute build as the debugging instrument `G`
Six independent faults all produce `meas_* == 0`. Each cycle returned exactly one bit ("still
zero"), which cannot distinguish them. I added on-chip diagnostic registers at fault **#6**; the very
next read named the fault unambiguously (`pll_locked=0` while `idelay_ready=1`).
**Cost:** ~4–5 build cycles (~2 hours) of low-information iteration.
**Avoided by:** the moment a second fault shares a symptom with the first, **stop fixing and start
instrumenting.** Observability is not a detour from the bug hunt; past N=2 it *is* the bug hunt.

### 5. Treating a vendor tool's output as a physical measurement `G` — my most consequential error
I ran the vendor's `acquire 16384 1` ("decimation 1"), counted 625.000 samples/period on a 100 kHz
tone, and declared **"Fs = 62.5000 MS/s exactly, measured."** I then derived the entire DCO
arithmetic from it (250 MHz returned clock, `create_clock -period 4.000`) and wrote it into the
constraints and the ledger as a measured fact.
**It is not a measurement — it is a tool's output under an assumption I never checked.** If
`acquire` floors decimation at 2 on LL boards, the true rate is 125 MS/s and every derived number is
2× off. Worse, it bears directly on the unsolved bug: if U18 is 62.5 MHz rather than 125 MHz, then
`CLKFBOUT_MULT = 8` puts the VCO at 500 MHz — **below the PLLE2 minimum — and the PLL can never
lock**, which is exactly the open symptom.
**Avoided by:** tag derived quantities as derived. A number is `[measured]` only when an instrument
touched the physical signal; everything else is `[inferred-from-tool]` and inherits that tool's
assumptions.

### 6. `mkoverlay.sh` refuses once the boot overlay is live `C:redpitaya`
`Error: Overlay already exists in the live tree`. The overlay only supplies device-tree nodes that
are already present; load the vendor `fpga.bit.bin` straight through the FPGA manager instead.
**Cost:** ~10 min, twice (I wrote the naive version into a script after already working around it
interactively — see #7).

### 7. Writing the naive version into a script after already hitting the workaround `G`
I had personally hit the `mkoverlay` failure and worked around it in an ad-hoc command, then wrote
`adc_reconfig.sh` using `mkoverlay.sh` anyway, and it failed on first run.
**Avoided by:** when you work around something interactively, the workaround — not the naive form —
is what goes into the script. **And commit it**: that script's fix is *still uncommitted*
`[verified-run]`.

### 8. Windows/environment papercuts `C:windows-fpga`
- Bare `python` is a Microsoft Store stub: prints "Python was not found", exit 49. Must prepend the
  real interpreter to `PATH` in **every** shell invocation. Bit me twice, once mid-task.
- `PYTHONPATH` needs `;` not `:` on Windows.
- `Start-Process` with a nested `cmd.exe /c` silently never launched Vivado. Use the call operator.
- Vivado litters `dfx_runtime.txt`, `retry_open_fs.log`, `retry_open_nr.log` into the repo root even
  with `-nojournal -nolog` `[verified-run]` — gitignore them.
**Cost:** ~20–30 min cumulative.

## Where the hours went

| rank | sink | what would have avoided it |
|---|---|---|
| 1 | Writing a serial-ADC front-end from scratch, then debugging faults it created | Acquire and vendor the vendor's working design for your board **first**; treat DIY as fallback |
| 2 | Low-information build cycles against a symptom shared by 6 faults | Build diagnostic registers as soon as **two** faults share a symptom |
| 3 | Trusting `WNS >= 0`; constraints silently applying nothing | Grep the build log for `12-4739 / 12-627 / 20-1307`; run `report_exceptions`; gate on it |
| 4 | Four edits that reported success and changed nothing (~3 builds) | Verify every edit against the artifact (`git diff`, `grep` the netlist), never the exit code |
| 5 | Chasing the BUFG through 3 builds on a hypothesis a scope would settle in minutes | Ask "what instrument answers this?" before "what edit do I try?" |
| 6 | Deriving the whole DCO arithmetic from a tool output labelled as a measurement | Tag `[measured]` vs `[inferred-from-tool]`; a tool flag is an assumption, not an instrument |
| 7 | Windows papercuts (Store-stub python, PATH, PowerShell quoting) | One documented env preamble, applied in every shell block |

---

FILE: 07_bootstrap_recommendations
==================================

## Phase and gate structure an FPGA bootstrap should impose

**Phase 0 — Platform archaeology (new; the phase I most wish had existed).**
*Before any RTL.* Acquire the vendor/reference design for the exact board. Read its top level for
every pin you will drive. **Measure the live platform** rather than assuming it: PS clock rates,
what configures external devices and when, what the boot process already did. Deliverable: a
`PLATFORM_FACTS.md` of measured values with the command that produced each.
*Gate: human reads it.* Four of my six faults (reset polarity, DCO loopback, SPI-config ownership,
FCLK rates) were **Phase-0 discoverable** and cost days by being discovered in Phase 5.

**Phase 1 — Contracts.** Register map / interfaces frozen, codegen wired up. *Human gate* (changing
a frozen contract is a decision, not an edit).

**Phase 2 — RTL + unit sim.** Cheap, fast loop. *Executable gate:* all testbenches PASS.

**Phase 3 — Composition.** Elaborate the whole top. *Executable gate:* exit 0, real modules bound,
only hard macros stubbed. Seconds; run it on every edit.

**Phase 4 — Build + timing.** *Executable gate, and this is the one to get right:*
`WNS >= 0 AND WHS >= 0 AND WPWS >= 0 AND TNS == 0 AND THS == 0`, **read from the
post-route-phys-opt report**, **AND** a clean constraint-application audit (no `12-4739`, `12-627`,
`20-1307`), **AND** `report_exceptions` showing each exception applied. Plus: **no near-zero WNS** —
if it closes only with `phys_opt`, it is not closed.
Deliverable alongside the bitstream: **the on-chip observability for Phase 5.** Diagnostic registers
are a Phase-4 deliverable, not a Phase-5 rescue.

**Phase 5 — Bring-up on bench hardware.** Vendor golden bitstream first as a hardware/RTL separator,
then ours, then the diagnostic decode, then physics-shape checks. *Executable gates throughout.*
**Not** a human gate per load — loads are cheap and reversible, and gating them throttles the loop
that most needs speed.

**Phase 6 — Closed loop on the real experiment.** *Human gate, per axis, every time.*

## Where the expensive/irreversible edge sits — and it is NOT where I first assumed

In FPGA work the *build* is expensive but reversible; the *bitstream load* is cheap and reversible
(keep a vendor golden image on the target and rollback is one command). Gating those is a mistake —
it slows the fast loop without protecting anything.

The genuinely irreversible edges, for this class of instrument:
1. **Driving actuators wired to real optics with a particle trapped.** A bad controller output can
   lose the particle (hours-to-days of re-trapping) or damage an AOM/EOM/piezo. *Human sits here,
   per axis, first close.* Corollary: actuator drive limits and slew clamps belong in gateware,
   enforced below the register interface, before Phase 6 ever runs.
2. **Upstream framework changes** — they affect other boards and other people's work.
3. **Frozen contract changes** — cheap to type, expensive to unwind across host/driver/DAQ.

Everything else should be automated and fast.

## Executable vs eyeball-only (admitted honestly)

**Genuinely executable:** codegen `--check`; elaboration exit code; testbench PASS/FAIL aggregation;
the timing thresholds above; the constraint-application grep; `bit2bin` sync-word assertion; `magic`
readback; `adc_diag` verdict; the four loopback shape checks (linearity, coherent-integration
scaling, phase concentration).

**Eyeball-only, and no amount of tooling fixed it:** whether a `set_multicycle_path` states a *true*
claim about launch/capture cycles; whether a deviation from vendored code is justified; whether a
physics interpretation is right; whether the register map models the right thing. These are exactly
where I made my worst calls, and they are where a human reviewer earns their keep — not on
"does it compile."

## What the generic and EE bootstraps miss or get wrong for gateware

- **Iteration-cost asymmetry should drive the whole structure.** Seconds vs ~25 minutes. Phases must
  be ordered to push every decidable question left of synthesis.
- **"Tests pass" is nearly uninformative about hardware.** Not one of six hardware faults was
  reachable by any testbench. A software-shaped bootstrap over-weights the test suite. **The
  blind-instrument table is the antidote and should be a required deliverable, authored early and
  updated whenever a check lies.**
- **The platform is a shared, externally-configured artifact.** Software bootstraps assume you own
  your process; on a hot-loaded SoC you own half a chip and someone else's bootloader owns the rest.
  Hence Phase 0.
- **Constraints are code that can silently not execute.** No software analogue — a linter does not
  quietly discard a rule and pass. Needs its own audit gate.
- **Vendor reference designs are the single highest-value artifact** and belong in Phase 0
  acquisition, not discovered mid-debug.
- **Tool success ≠ change applied.** Verification against artifacts must be a stated norm.
- **What they should drop:** per-bitstream human gates; any requirement for waveform review (I closed
  everything with text-verdict sims and never opened a viewer); heavy coverage/formal discipline at
  bring-up phase — it buys little against the failure modes that actually dominate.

## Reconstructed `PIPELINE_LOG.md` (process lessons, not technical results)

> Litmus applied: *would this have helped on a completely different FPGA project?*

- **2026-07-19 — A green gate measured nothing.** Discovered the async clock groups had never
  applied in *any* build (`12-4739`, PS clocks absent at synthesis time). Every "timing clean" claim
  before this was partly vacuous. **Process fix:** gates must verify they *ran*, not just that they
  passed. Added a constraint-application grep to the build gate.
- **2026-07-19 — My own brief carried a defect into a subagent task.** I told a worker
  `adc_rst_o = 1'b1` was correct; it was fatally wrong. The reviewer contradicted me anyway because
  it had an authority to check against (the vendor source). **Process fix:** give reviewers a
  checkable external authority, and never state an unverified assumption as a constraint in a task
  brief. Briefs carry the author's stale beliefs at full confidence.
- **2026-07-19 — Two agents both missed the same defect for the same reason.** Implementer and
  adversarial reviewer both checked *fidelity to the vendor reference*; neither caught an
  unsynchronised CDC that exists only because our design deviates from that reference. **Process
  fix:** when a design intentionally deviates, add an explicit review question about the deviation —
  "fidelity" review is structurally blind there.
- **2026-07-19 — A subagent caught two errors in my instructions.** My FIX-5 spec said to edge-detect
  a signal that is a level (would have produced a dead datapath that still elaborates), and proposed
  a single holding register whose timing argument does not close. **Process fix:** specify the
  *intent and constraint* to workers, not the mechanism; leave mechanism to whoever reads the RTL.
- **2026-07-19 — Six faults, one symptom, N build cycles.** **Process fix:** the trigger for building
  observability is "two faults shared a symptom," not "I am out of ideas."
- **2026-07-19 — I labelled a tool's output a measurement** and derived a constraint from it.
  **Process fix:** distinguish `[measured]` from `[inferred-from-tool]` in the ledger; propagate the
  weaker tag through everything derived.
- **2026-07-19 — Three fixes for one bug, all silently ineffective.** **Process fix:** after any fix
  whose mechanism is a tool directive (attribute, constraint, property), verify against the
  implemented artifact before rebuilding on top of it. Bit-identical output = the change did not land.
- **2026-07-19 — I kept reaching for a rebuild when the question was physical.** Three builds spent
  on a hypothesis a scope settles in minutes. **Process fix:** ask "what instrument answers this?"
  before "what edit do I try?" — and escalate to the human for bench instruments early, since that is
  a request, not a blocker.
- **2026-07-20 — A rejected fix stayed rejected because the reasoning was written down.** The PID
  multicycle temptation recurred in a later session and was correctly re-rejected, citing the
  original entry. **Process fix:** record *rejected* options and why, not only chosen ones. Negative
  decisions are the ones that get silently re-litigated.

## The ten facts I would transmit

1. **Get the vendor's working design for your exact board before writing RTL.** It answers pin
   polarity, clocking topology and init sequencing definitively. My two worst bugs were authored by
   not doing this.
2. **On a hot-loaded SoC, the bitstream does not configure the PS.** Clock rates come from the
   bootloader. Measure them on the target (`/sys/kernel/debug/clk/*/clk_rate`) and make the design
   match reality — the BD's `FREQMHZ` property is documentation, not control.
3. **"Timing clean" is not `WNS >= 0`.** Check `WHS`, `WPWS`, `TNS`, `THS`, read the
   *post-route-phys-opt* report, and **verify your constraints actually applied** (`12-4739`,
   `12-627`, `20-1307`). A CRITICAL WARNING is not an error.
4. **Verify every edit against the artifact, never the exit code.** Tools report success for changes
   that did not land — four times in one session for me. Bit-identical output is your detector.
5. **When two faults share one symptom, stop fixing and start instrumenting.** Build diagnostic
   registers that decode to *one named failure case* with a next action. It is a build-cycle
   deliverable, not a last resort.
6. **Keep the vendor's known-good bitstream on the target.** It is simultaneously your rollback and
   your hardware-vs-RTL separator — the cheapest safety net in this class of work.
7. **"The number went up" is not evidence.** Test the shape the physics demands: linearity,
   coherent-integration scaling (×2 gate → ×2 magnitude; noise gives ×1.4, a stuck bus ×1.0), phase
   stability. DC offsets and bit-rotated words make numbers go up.
8. **A multicycle path is a claim about launch and capture cycles — verify it in the RTL.** "This
   block only updates at 10 kHz" is not the question; "are these two flops one clock apart" is. When
   the claim is false, pipeline instead. A false multicycle closes timing and corrupts hardware.
9. **Vendor third-party RTL byte-identical, and make any deviation loud** — in the file header, with
   what was tried first, why it failed, and a re-vendoring warning. Silent deviations are landmines.
10. **Simulation cannot see the things that break hardware.** Write the blind-instrument table early
    — for each gate, "what class of defect can this never see?" — and add a row every time a check
    passes while the hardware is broken. It is the highest-value document I produced.
