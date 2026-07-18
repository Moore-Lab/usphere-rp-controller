#!/usr/bin/env python3
"""verify_regs.py — assert the generated Board A / Board B register banks equal
the FROZEN register contract of docs/INTERFACES.md §1 (and the §3 record width).

This is an independent transcription of the contract (names, access, source,
bitfields, and the const/reset values §1 fixes) checked against the committed,
generated `registers_board_{a,b}.py` modules in fpga/board_{a,b}/. Byte offsets
are generator-allocated and therefore NOT checked here. Exit 0 on full match;
non-zero with a printed diff otherwise.

Run:  python fpga/verify_regs.py
"""

from __future__ import annotations

import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def _load(mod_name, rel_path):
    path = os.path.join(HERE, rel_path)
    spec = importlib.util.spec_from_file_location(mod_name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


# --- expected-contract builders (INTERFACES.md §1) ------------------------

def rw(fields=None, reset=None):
    return {"access": "rw", "source": "n/a", "fields": fields or {}, "reset": reset}


def ro_in(fields=None):
    return {"access": "ro", "source": "input", "fields": fields or {}, "reset": None}


def ro_const(reset):
    return {"access": "ro", "source": "const", "fields": {}, "reset": reset}


# Shared header/buffer/reserved blocks common to both boards. `reset=None`
# means "not fixed by the contract — don't assert the value".
def _shared(words_per_record, control_fields, extra_header=None):
    regs = {
        "control": rw(fields=control_fields, reset=None),
        "magic": ro_const(0xDEADBEEF),
        "scratch": rw(),
        "gate_cycles_com": rw(),
        "threshold": rw(),
        "sync_control": rw(fields={"master_en": (0, 0), "slave_en": (1, 1),
                                   "retransmit_en": (2, 2)}),
        # streaming buffer + drop detection (§3)
        "buffer_enable": rw(fields={"enable": (0, 0)}),
        "buffer_write_ptr": ro_in(),
        "buffer_write_count": ro_in(),
        "buffer_read_count": rw(),           # host-written
        "buffer_drop_count": ro_in(),
        "buffer_depth": {"access": "ro", "source": "const", "fields": {}, "reset": None},
        "buffer_words_per_record": ro_const(words_per_record),  # 7 for A / 6 for B
        # reserved decoupling plane (inert in v1)
        "interboard_control": rw(reset=0x0),
        "decouple_bypass": rw(reset=0x1),    # reset 1 = pass-through (FROZEN)
        "decouple_coeff_0": rw(reset=0x0),
        "decouple_coeff_1": rw(reset=0x0),
    }
    if extra_header:
        regs.update(extra_header)
    return regs


_PID_GAINS_FIELDS = {"kp": (16, 31), "ki": (0, 15)}
_PID_STATUS_FIELDS = {"sat_high": (0, 0), "sat_low": (1, 1)}


def _lock_in_lane(axis):
    """CoM lock_in lane registers, INTERFACES.md §1, suffixed by axis letter."""
    s = "_" + axis
    return {
        "lockin_ref_tw" + s: rw(),
        "drive_amplitude" + s: rw(),
        "pid_setpoint" + s: rw(),
        "pid_gains" + s: rw(fields=_PID_GAINS_FIELDS),
        "nco_shift" + s: rw(),
        "pid_output" + s: ro_in(),
        "pid_status" + s: ro_in(fields=_PID_STATUS_FIELDS),
        "meas_i" + s: ro_in(),
        "meas_q" + s: ro_in(),
        "meas_mag" + s: ro_in(),
    }


def _freq_counter_lane(axis):
    """Spin freq_counter lane registers, INTERFACES.md §1."""
    s = "_" + axis
    return {
        "nco_tuning_word" + s: rw(),
        "nco_amplitude" + s: rw(),
        "freq_count_dec" + s: ro_in(),
        "amp_dec" + s: ro_in(),
        "pid_setpoint" + s: rw(),
        "pid_gains" + s: rw(fields=_PID_GAINS_FIELDS),
        "nco_shift" + s: rw(),
        "pid_output" + s: ro_in(),
        "pid_status" + s: ro_in(fields=_PID_STATUS_FIELDS),
        "lock_status" + s: ro_in(fields={"locked": (0, 0)}),
        "lock_target_tw" + s: rw(),
        "lock_ramp_rate" + s: rw(),
        "lock_capture_win" + s: rw(),
    }


def expected_board_a():
    control = {"sys_enable": (0, 0), "dac_enable": (1, 1), "phase_reset": (2, 2),
               "pid_enable_x": (3, 3), "pid_enable_y": (4, 4)}
    regs = _shared(0x7, control)
    regs.update(_lock_in_lane("x"))
    regs.update(_lock_in_lane("y"))
    return regs


def expected_board_b():
    control = {"sys_enable": (0, 0), "dac_enable": (1, 1), "phase_reset": (2, 2),
               "pid_enable_z": (3, 3), "pid_enable_spin": (4, 4),
               "lock_enable_spin": (5, 5)}
    # Board B adds a spin measurement-window register to the header.
    regs = _shared(0x6, control, extra_header={"gate_cycles_spin": rw()})
    regs.update(_lock_in_lane("z"))
    regs.update(_freq_counter_lane("spin"))
    return regs


# --- comparison -----------------------------------------------------------

def _fields_to_ranges(fmeta):
    """Generated REGISTERS field cell is {name: (mask, lsb)}; convert to
    {name: (lsb, msb)} for comparison."""
    out = {}
    for name, (mask, lsb) in fmeta.items():
        width = bin(mask >> lsb).count("1")
        out[name] = (lsb, lsb + width - 1)
    return out


def check(board_name, expected, mod):
    errs = []
    if getattr(mod, "BASE_ADDRESS", None) != 0x40000000:
        errs.append("BASE_ADDRESS != 0x40000000 (got {!r})".format(
            getattr(mod, "BASE_ADDRESS", None)))
    if getattr(mod, "DATA_WIDTH", None) != 32:
        errs.append("DATA_WIDTH != 32 (got {!r})".format(getattr(mod, "DATA_WIDTH", None)))

    got = mod.REGISTERS
    exp_names = set(expected)
    got_names = set(got)
    missing = exp_names - got_names
    extra = got_names - exp_names
    for n in sorted(missing):
        errs.append("MISSING register '{}'".format(n))
    for n in sorted(extra):
        errs.append("UNEXPECTED register '{}'".format(n))

    for n in sorted(exp_names & got_names):
        e = expected[n]
        g = got[n]
        if g["access"] != e["access"]:
            errs.append("{}: access {!r} != expected {!r}".format(n, g["access"], e["access"]))
        if e["access"] == "ro" and g.get("source") != e["source"]:
            errs.append("{}: source {!r} != expected {!r}".format(n, g.get("source"), e["source"]))
        # bitfields (name -> [lsb, msb])
        g_fields = _fields_to_ranges(g.get("fields", {}))
        if g_fields != e["fields"]:
            errs.append("{}: fields {} != expected {}".format(n, g_fields, e["fields"]))
        # const / reset values that the contract fixes
        if e["reset"] is not None and g.get("reset") != e["reset"]:
            errs.append("{}: reset 0x{:x} != expected 0x{:x}".format(
                n, g.get("reset", 0), e["reset"]))

    if errs:
        print("FAIL {} ({} problem(s)):".format(board_name, len(errs)))
        for m in errs:
            print("  - " + m)
        return False
    print("OK {}: {} registers match INTERFACES.md §1".format(board_name, len(expected)))
    return True


def main():
    mod_a = _load("registers_board_a", os.path.join("board_a", "registers_board_a.py"))
    mod_b = _load("registers_board_b", os.path.join("board_b", "registers_board_b.py"))

    ok = True
    ok &= check("board_a", expected_board_a(), mod_a)
    ok &= check("board_b", expected_board_b(), mod_b)

    # §3 record-width consistency: words_per_record const must be 7 (A) / 6 (B).
    if mod_a.REGISTERS["buffer_words_per_record"]["reset"] != 7:
        print("FAIL: board_a words_per_record != 7"); ok = False
    if mod_b.REGISTERS["buffer_words_per_record"]["reset"] != 6:
        print("FAIL: board_b words_per_record != 6"); ok = False

    if ok:
        print("\nAll register sets match the frozen INTERFACES.md §1/§3 contract.")
        return 0
    print("\nRegister verification FAILED.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
