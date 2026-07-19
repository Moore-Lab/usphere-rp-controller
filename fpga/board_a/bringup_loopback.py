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

        checks = [("rises with drive", _check_rises(results))]
        checks.append(("linear in drive", _check_linear(results)))
        checks.append(("coherent in gate", _check_gate_scaling(b, args, amps[-1])))
        checks.append(("phase-stable", _check_phase_stable(b)))

        print("\n{:<20} {}".format("CHECK", "RESULT"))
        for name, (ok_i, detail) in checks:
            print("{:<20} {:<5} {}".format(name, "PASS" if ok_i else "FAIL", detail))

        ok = all(c[1][0] for c in checks)
        print("\n{}".format("PASS: the DAC -> ADC -> lock-in chain is live and behaving as a lock-in."
                            if ok else "FAIL: see the failing checks above."))
        if not checks[0][1][0]:
            print("  meas_mag is flat => no ADC data reaching the lock-in at all. Check, in order:")
            print("   1. Was scripts/adc_reconfig.sh run? Without reg 0x07=0x4B the ADC is not in")
            print("      2-wire/16-bit mode and the deserializer's lane mapping is meaningless.")
            print("   2. Is adc_rst_o driven 0? ADC_RESET (T17) is ACTIVE HIGH; a 1 holds the ADC")
            print("      in reset AND wipes the SPI configuration from step 1.")
            print("   3. Scope the returned DCO: it must be 250 MHz. The 4.000 ns constraint is")
            print("      derived from the measured Fs, not directly observed.")
            print("  Re-run the known-good reference first (RedPitaya's own bitstream + generate/")
            print("  acquire) to confirm the board and the loopback cable are still good -- a")
            print("  1 Vpp 1 kHz sine should read back as a clean +/-15855-count sine.")
        elif not ok:
            print("  meas_mag responds, so the ADC IS delivering data -- but not like a lock-in.")
            print("  A response that rises without being linear/coherent/phase-stable usually means")
            print("  the lanes are mis-aligned (bit-rotated or channel-swapped words) rather than dead.")
        return 0 if ok else 2


# --- discriminators -------------------------------------------------------------------------
# "meas_mag went up" is weak evidence: a DC offset, a stuck bus, or bit-rotated words can all
# produce a rising number. These check that the response has the SHAPE of a coherent lock-in.

def _check_rises(results):
    """Necessary but not sufficient: magnitude must grow with drive amplitude."""
    zero_mag = max(results[0][1], results[0][2])
    full_mag = max(results[-1][1], results[-1][2])
    ok = full_mag > 4 * max(zero_mag, 1)
    return ok, "zero={} full={}".format(zero_mag, full_mag)

def _check_linear(results):
    """A lock-in's magnitude is LINEAR in drive amplitude (it is a coherent projection, not
    a power measurement). Compare mag/amp across the non-zero points: a real chain holds the
    ratio to within a few percent; garbage or a saturating/rotated word does not."""
    pts = [(a, m) for a, m, _ in results if a > 0 and m > 0]
    if len(pts) < 3:
        return False, "too few non-zero points to fit"
    ratios = [m / float(a) for a, m in pts]
    spread = (max(ratios) - min(ratios)) / (sum(ratios) / len(ratios))
    return spread < 0.20, "mag/amp spread = {:.1%} (want <20%)".format(spread)

def _check_gate_scaling(b, args, amp):
    """Coherent integration: doubling gate_cycles_com doubles the accumulated magnitude, because
    signal adds coherently over the window. Incoherent noise would grow only as sqrt(N), and a
    latched-constant bus would not grow at all -- so this separates 'real tone' from 'artifact'."""
    b.write("drive_amplitude_x", amp)
    out = {}
    for gate in (args.gate, args.gate * 2):
        b.write("gate_cycles_com", gate)
        time.sleep(0.05)
        out[gate] = b.read("meas_mag_x")
    b.write("gate_cycles_com", args.gate)                  # restore
    lo, hi = out[args.gate], out[args.gate * 2]
    if lo <= 0:
        return False, "no signal at the base gate length"
    ratio = hi / float(lo)
    # ~2.0 => coherent (signal).  ~1.4 => sqrt(N), i.e. noise.  ~1.0 => not integrating at all.
    return 1.7 < ratio < 2.3, "x2 gate -> x{:.2f} mag (coherent=2.0, noise=1.4, stuck=1.0)".format(ratio)

def _check_phase_stable(b, n=8):
    """The loopback path has a fixed delay, so the demodulated (I,Q) vector must sit at a STABLE
    phase. Random or drifting phase across repeated reads means the words are not being captured
    consistently (mis-aligned lanes / a marginal CDC), even if |mag| looks plausible."""
    import math
    angles = []
    for _ in range(n):
        i = _signed(b.read("meas_i_x")); q = _signed(b.read("meas_q_x"))
        if i == 0 and q == 0:
            return False, "I/Q both zero"
        angles.append(math.atan2(q, i))
        time.sleep(0.02)
    # circular spread, so that the +/-pi wrap does not fake a failure
    mx = sum(math.cos(a) for a in angles) / len(angles)
    my = sum(math.sin(a) for a in angles) / len(angles)
    r = math.hypot(mx, my)                                  # 1.0 = perfectly stable phase
    return r > 0.95, "phase concentration r={:.3f} (want >0.95)".format(r)

def _signed(v, bits=32):
    return v - (1 << bits) if v & (1 << (bits - 1)) else v

if __name__ == "__main__":
    sys.exit(main())
