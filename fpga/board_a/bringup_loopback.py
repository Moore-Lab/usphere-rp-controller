#!/usr/bin/env python3
"""Board A (65-16 TI) loopback bring-up: validate the full DAC -> ADC -> lock-in chain.

Wiring under test (hardware loopback DAC1->ADC1, DAC2->ADC2):
    reg drive_amplitude_x + lockin_ref_tw_x  ->  nco_summer -> dac_sine -> dac_interface_ll (ch A)
    ...electrical loopback...                ->  adc_frontend_ll (serial-LVDS + ISERDES) -> lock_in
    lock_in demodulates ch A against lockin_ref_tw_x  ->  meas_mag_x

Because the drive tone and the demod reference share `lockin_ref_tw_x` (INTERFACES S2), an
open-loop drive tone loops back and demodulates against itself: meas_mag must RISE with
drive_amplitude and sit near zero with no drive. If meas_mag does NOT track the drive, the
serial-ADC (ISERDES) framing/IDELAY is not yet aligned -> that is the on-hardware bring-up
step (tune IDELAY taps / BITSLIP), and this script is the vehicle for it.

Prereqs (do these first):
  0. Configure the ADC. The AD3663's 2-wire/16-bit mode (reg 0x07=0x4B) is NOT the
     power-on default, and this bitstream contains no SPI master by design. Run
     scripts/adc_reconfig.sh (load RedPitaya v0.94 fpga.bit.bin -> rp_power_on -C2 ->
     load ours); the ADC retains the configuration across the reconfiguration, which
     is why our design holds ADC_SEN deasserted and ADC_RESET (active HIGH) at 0.
     Note `rp_power_on -C2` CANNOT be run against our bitstream: the overlay's SPI
     master lives at fpga_base 0x40000000 + 0x50, which is our own register base.
  1. Load the bitstream on the board (system_wrapper.bit).  See load_bitstream() below or:
       scp .../impl_1/system_wrapper.bit root@<ip>:/tmp/board_a.bit
       ssh root@<ip> 'cat /tmp/board_a.bit > /dev/xdevcfg'   # or fpgautil -b, per RP OS
  2. Have PYTHONPATH include the framework host + the generated registers:
       PYTHONPATH=<repo>/red-pitiya-feedback-controller/host:<repo>/fpga/board_a

Usage:
  python fpga/board_a/bringup_loopback.py <board_ip> [--tone-hz 1e6] [--gate 6250]
"""
from __future__ import print_function
import argparse, subprocess, sys, time

# Generated register map (fpga/board_a/registers_board_a.py) + framework host package.
import registers_board_a as regs                 # noqa: E402  (on PYTHONPATH)
from rp_optomech.board import BoardSession, start_daemon  # noqa: E402

ADC_FS = 62.5e6          # 65-16 TI ADC sample rate (the lock-in / NCO sample domain)
PHASE_BITS = 32

def tw_for_hz(hz):
    """Reference-NCO tuning word for a demod/drive tone at `hz` (advances at ADC_FS)."""
    return int(round(hz * (2 ** PHASE_BITS) / ADC_FS)) & 0xFFFFFFFF

def load_bitstream(ip, bit_path):
    """SCP the bitstream to the board and program the PL. RP-OS dependent; adjust if needed."""
    subprocess.check_call(["scp", "-q", bit_path, "root@{}:/tmp/board_a.bit".format(ip)])
    # Try fpgautil first (newer RP OS), fall back to xdevcfg (older).
    load = ("(fpgautil -b /tmp/board_a.bit 2>/dev/null) || "
            "(cat /tmp/board_a.bit > /dev/xdevcfg)")
    subprocess.check_call(["ssh", "root@{}".format(ip), load])
    time.sleep(0.5)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ip", help="Board A IP / hostname")
    ap.add_argument("--bitstream", help="system_wrapper.bit to program first (optional)")
    ap.add_argument("--tone-hz", type=float, default=1e6, help="drive+demod tone (Hz)")
    ap.add_argument("--gate", type=int, default=6250, help="gate_cycles_com (ADC samples; 6250=100us)")
    ap.add_argument("--amps", default="0,1000,2000,4000,8000", help="drive_amplitude sweep")
    args = ap.parse_args()

    if args.bitstream:
        print("Programming PL with", args.bitstream)
        load_bitstream(args.ip, args.bitstream)

    ref_tw = tw_for_hz(args.tone_hz)
    amps = [int(a) for a in args.amps.split(",")]
    print("Tone {:.3g} Hz -> ref_tw=0x{:08x}, gate={} samples\n".format(args.tone_hz, ref_tw, args.gate))

    with BoardSession(args.ip, regs) as b:          # start_daemon runs over SSH
        assert b.read("magic") == 0xDEADBEEF, "bridge sanity (magic) failed - is the bitstream loaded?"
        # Open-loop: enable the system + DAC, leave the PIDs OFF so the DAC emits the pure tone.
        b.write("control", 0)
        b.write_field("control", "sys_enable", 1)
        b.write_field("control", "dac_enable", 1)          # pid_enable_x/y stay 0 (open loop)
        b.write("gate_cycles_com", args.gate)
        for lane in ("x", "y"):
            b.write("lockin_ref_tw_" + lane, ref_tw)

        print("{:>10}  {:>12}  {:>12}".format("drive_amp", "meas_mag_x", "meas_mag_y"))
        results = []
        for amp in amps:
            b.write("drive_amplitude_x", amp)
            b.write("drive_amplitude_y", amp)
            time.sleep(0.05)                               # let a few gate windows elapse
            mx = b.read("meas_mag_x"); my = b.read("meas_mag_y")
            results.append((amp, mx, my))
            print("{:>10}  {:>12}  {:>12}".format(amp, mx, my))

        # Verdict: magnitude should rise monotonically with drive (chain works); flat/zero =>
        # the ISERDES framing/IDELAY is not aligned yet (do the on-hardware tap tuning).
        zero_mag = max(results[0][1], results[0][2])
        full_mag = max(results[-1][1], results[-1][2])
        ok = full_mag > 4 * max(zero_mag, 1)
        print("\n{}: meas_mag {} with drive (zero={}, full={})".format(
            "PASS" if ok else "NO RESPONSE", "rises" if ok else "does NOT rise", zero_mag, full_mag))
        if not ok:
            print("  -> serial-ADC (ISERDES) capture not aligned. Next: sweep IDELAY taps / BITSLIP,")
            print("     re-run, and confirm meas_mag tracks the drive before closing any loop.")
        return 0 if ok else 2

if __name__ == "__main__":
    sys.exit(main())
