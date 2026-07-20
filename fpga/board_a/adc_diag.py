#!/usr/bin/env python3
"""Board A ADC front-end diagnostic: read the bring-up registers and name the failure.

Run ON the board (needs /dev/mem):   python3 adc_diag.py

Reads the INTERFACES S1.1 diagnostics (adc_debug_status 0x94, adc_valid_count 0x98,
adc_raw_sample 0x9c, adc_frame_debug 0xa0) and decodes them into ONE named case, so a
bring-up session ends with a specific next action rather than "still zero".

Prereq: scripts/adc_reconfig.sh must have been run (v0.94 overlay -> rp_power_on -C2 ->
our bitstream). Without it the ADC is not in 2-wire/16-bit mode and case E is expected.
"""
import mmap, os, struct, time

BASE = 0x40000000
R_CONTROL, R_MAGIC, R_GATE = 0x00, 0x04, 0x0c
R_TWX, R_AMPX = 0x44, 0x48
R_STATUS, R_VCOUNT, R_RAW, R_FRAME = 0x94, 0x98, 0x9c, 0xa0

f = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(f, 4096, offset=BASE)
rd = lambda o: struct.unpack("<I", m[o:o + 4])[0]
wr = lambda o, v: m.__setitem__(slice(o, o + 4), struct.pack("<I", v & 0xffffffff))


def s16(v):
    return v - 65536 if v & 0x8000 else v


magic = rd(R_MAGIC)
print("magic = 0x%08x %s" % (magic, "" if magic == 0xDEADBEEF else "  <-- BRIDGE BAD, stop here"))
if magic != 0xDEADBEEF:
    raise SystemExit(2)

# Drive a tone so there is something to see if the link is alive.
wr(R_CONTROL, 0x03)
wr(R_GATE, 6250)
wr(R_TWX, 0x04189374)          # 1 MHz at 62.5 MS/s
wr(R_AMPX, 8000)
time.sleep(0.2)

st = rd(R_STATUS)
pll, rdy, en, dv, tog = (st >> 0) & 1, (st >> 1) & 1, (st >> 2) & 1, (st >> 3) & 1, (st >> 4) & 1

# adc_valid_count is free-running and wraps every ~68.7 s at 62.5 MS/s, so a single
# absolute read means nothing -- difference two reads.
v0 = rd(R_VCOUNT); time.sleep(0.20); v1 = rd(R_VCOUNT)
dv_rate = ((v1 - v0) & 0xffffffff) / 0.20

fr = rd(R_FRAME)
a_or      = fr & 0xffff
bslip     = (fr >> 16) & 0x7
a_changed = (fr >> 19) & 1
churn     = (fr >> 20) & 0xff
dv_rise   = (fr >> 28) & 0xf

raws = []
for _ in range(4):
    r = rd(R_RAW); raws.append((s16(r & 0xffff), s16((r >> 16) & 0xffff))); time.sleep(0.03)

print("\nadc_debug_status = 0x%02x   pll_locked=%d idelay_ready=%d adc_en=%d dv_level=%d tog=%d"
      % (st, pll, rdy, en, dv, tog))
print("adc_valid_count  : %.3g pulses/s   (expect ~6.25e7 when healthy, 0 when dead)" % dv_rate)
print("adc_frame_debug  : bitslip_cnt=%d churn=%d dv_rise=%d a_changed=%d a_or=0x%04x"
      % (bslip, churn, dv_rise, a_changed, a_or))
print("adc_raw_sample   : " + "  ".join("(%d,%d)" % t for t in raws))

print("\n--- verdict ---")
if not pll:
    print("A. PLL NEVER LOCKS. The front-end PLL is fed from dac_clk_i (U18, the 125 MHz board")
    print("   oscillator) -- independent of the ADC. Check the U18 constraint and that")
    print("   dac_clk_o was NOT re-added driving that pin.")
elif not rdy:
    print("B. IDELAYCTRL NEVER READY -- its REFCLK is wrong or absent. Check idelay_refclk is")
    print("   wired to ps_0/FCLK_CLK3 and confirm on the board:")
    print("     cat /sys/kernel/debug/clk/fclk3/clk_rate   # must be ~199999998")
    print("   NOTE: PS FCLK rates come from the RedPitaya BOOT config, not this bitstream.")
elif not en:
    print("C. adc_en NEVER ASSERTS while the PLL is locked -- rst_n is stuck asserted.")
    print("   (Status bits still track because their synchronisers have no reset term.)")
elif dv_rate > 1e6:
    if not a_changed:
        print("F. WORDS ARRIVING BUT CONSTANT (value %s). The link runs but carries no signal:"
              % (raws[0],))
        print("   check the DAC actually drives the loopback, and that drive_amplitude != 0.")
    else:
        print("HEALTHY: the deserializer is delivering varying words at ~%.3g Sa/s." % dv_rate)
        print("   If meas_mag is still 0, the fault is now DOWNSTREAM of the ADC (lock-in")
        print("   reference/gate), not in the front-end.")
elif churn:
    print("E. FRAME NEVER ALIGNS, but the word clock IS running (bitslip search is churning).")
    print("   The ADC is clocked but its output format is not what adc366x_top expects ->")
    print("   almost always: scripts/adc_reconfig.sh was not run, so reg 0x07=0x4B")
    print("   (2-wire/16-bit mode) was never written. Run it and re-test.")
else:
    print("D. WORD CLOCK NOT RUNNING -- no returned DCO / BUFR dead (churn frozen at 0,")
    print("   dv_level=0). The ADC is not serialising at all: check that ADDCLKIN is being")
    print("   driven out (adc_dclk_o), and that adc_rst_o is 0 (ADC_RESET is ACTIVE HIGH).")

wr(R_AMPX, 0)
