#!/usr/bin/env python
"""regspec/gen_all.py — thin shim onto the framework register generator.

The generator itself is FRAMEWORK code and lives upstream at
    red-pitiya-feedback-controller/regspec/gen_all.py
(reuse over reinvention — CLAUDE.md). This shim exists only so that the
documented per-board command

    python regspec/gen_all.py regspec/specs/board_a.yaml [--check]

works from this repo's root without the caller having to remember the
submodule path AND the right --outdir. It forwards every argument through,
defaulting --outdir to the board directory that owns the generated files:

    regspec/specs/board_a.yaml -> fpga/board_a/
    regspec/specs/board_b.yaml -> fpga/board_b/

Outputs (all GENERATED — never hand-edit):
    fpga/<board>/<board>_regs.v          AXI4-Lite slave register file
    fpga/<board>/registers_<board>.py    host/board Python register module
    fpga/<board>/<board>_registers.md    docs table
"""

from __future__ import annotations

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
FRAMEWORK_REGSPEC = os.path.join(ROOT, "red-pitiya-feedback-controller", "regspec")

if not os.path.isdir(FRAMEWORK_REGSPEC):
    sys.exit(
        "regspec/gen_all.py: framework generator not found at\n"
        "    {}\n"
        "The red-pitiya-feedback-controller submodule is not checked out.\n"
        "Run: git submodule update --init".format(FRAMEWORK_REGSPEC)
    )

sys.path.insert(0, FRAMEWORK_REGSPEC)

import gen_all as _framework_gen_all  # noqa: E402


def _default_outdir(spec_path):
    """regspec/specs/board_a.yaml -> <root>/fpga/board_a (None if not a board spec)."""
    stem = os.path.splitext(os.path.basename(spec_path))[0]
    candidate = os.path.join(ROOT, "fpga", stem)
    return candidate if os.path.isdir(candidate) else None


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)

    # Inject --outdir only when the caller did not supply one.
    if not any(a == "--outdir" or a.startswith("--outdir=") for a in argv):
        positionals = [a for a in argv if not a.startswith("-")]
        if positionals:
            outdir = _default_outdir(positionals[0])
            if outdir:
                argv += ["--outdir", outdir]

    return _framework_gen_all.main(argv)


if __name__ == "__main__":
    sys.exit(main())
