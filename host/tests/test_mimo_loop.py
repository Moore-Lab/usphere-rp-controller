"""Hardware-free acceptance for the Plane-2 host MIMO loop (WP-MIMO-HOST).

Exercised entirely against the framework's in-process ``FakeDaemon`` (no Red Pitaya):
  (a) a K-solve unit test — diagonal default + a known 2-axis coupling;
  (b) a loop run against a simulated / loopback board sustaining >= the requested rate
      with the drop handshake reconciling (no undetected loss).

Run:
  PYTHONPATH=<framework>/host python -m pytest host/tests/test_mimo_loop.py -q
"""

import os
import sys
import time

import numpy as np
import pytest

# --- make the framework fake_daemon + the generated register modules importable ---
_HERE = os.path.dirname(os.path.abspath(__file__))
_HOST = os.path.dirname(_HERE)                       # host/ (this worktree)
_ROOT = os.path.dirname(_HOST)                       # worktree root
sys.path.insert(0, _HOST)                            # host/mimo_loop.py

# The main tree holds the generated register modules + the framework submodule.
_MAIN = r"C:/Users/yalem/OneDrive/Desktop/usphere-feedback-controller"
_FW_TESTS = os.path.join(_MAIN, "red-pitiya-feedback-controller", "host",
                         "rp_optomech", "tests")
sys.path.insert(0, _FW_TESTS)                        # fake_daemon.py
sys.path.insert(0, os.path.join(_MAIN, "fpga", "board_a"))   # registers_board_a
sys.path.insert(0, os.path.join(_MAIN, "fpga", "board_b"))   # registers_board_b

import registers_board_a as regs_a       # noqa: E402
import registers_board_b as regs_b       # noqa: E402
from fake_daemon import FakeDaemon        # noqa: E402
from rp_optomech.board import BoardSession  # noqa: E402

import mimo_loop                          # noqa: E402
from mimo_loop import (                   # noqa: E402
    MIMOLoop, DT_BOARD_A, DT_BOARD_B, load_coupling_matrix, AXES,
)

SBUF_BASE = mimo_loop.DEFAULT_SBUF_BASE
DEPTH = 64          # small ring so wraparound / drops are cheap to exercise


# --------------------------------------------------------------------------- #
# Simulated board: a FakeDaemon plus an in-test model of the PL ring buffer.
# --------------------------------------------------------------------------- #
class SimBoard(object):
    """A hardware-free board: FakeDaemon + a producer that models the PL FIFO.

    ``produce(records)`` writes records into the circular BRAM exactly as the PL
    would (overwriting the oldest slot when full relative to the host's
    ``buffer_read_count``, bumping ``buffer_drop_count``), and updates the ro
    ``buffer_write_count`` / ``buffer_write_ptr`` inputs.
    """

    def __init__(self, regs, dtype, depth=DEPTH):
        self.regs = regs
        self.dtype = dtype
        self.wpr = dtype.itemsize // 4
        self.depth = depth
        self.fake = FakeDaemon(regs)
        # shrink the ring for the test (buffer_depth is a const the host reads)
        self.fake.set_input(regs.REGISTERS["buffer_depth"]["offset"], depth)
        self.board = BoardSession("127.0.0.1", regs, port=self.fake.port, start=False)
        self.write_count = 0
        self.drop_count = 0

    def _read_count(self):
        return self.fake.store.get(self.regs.REGISTERS["buffer_read_count"]["offset"], 0)

    def produce(self, records):
        for rec in np.atleast_1d(records):
            slot = self.write_count % self.depth
            words = np.frombuffer(np.asarray(rec).tobytes(), dtype="<u4")
            for w in range(self.wpr):
                self.fake.set_bram(SBUF_BASE + (slot * self.wpr + w) * 4, int(words[w]))
            # PL drops the oldest if the host hasn't kept read_count within a depth.
            if self.write_count - self._read_count() >= self.depth:
                self.drop_count += 1
            self.write_count += 1
        off = self.regs.REGISTERS
        self.fake.set_input(off["buffer_write_count"]["offset"], self.write_count)
        self.fake.set_input(off["buffer_write_ptr"]["offset"], self.write_count % self.depth)
        self.fake.set_input(off["buffer_drop_count"]["offset"], self.drop_count)

    def close(self):
        self.board.close()
        self.fake.close()


def make_recs_a(scs):
    n = len(scs)
    r = np.zeros(n, dtype=DT_BOARD_A)
    r["sample_count"] = np.asarray(scs, dtype=np.uint32)
    r["x_i"] = np.asarray(scs, dtype=np.int32) * 2
    r["y_i"] = np.asarray(scs, dtype=np.int32) * 3
    return r


def make_recs_b(scs):
    n = len(scs)
    r = np.zeros(n, dtype=DT_BOARD_B)
    r["sample_count"] = np.asarray(scs, dtype=np.uint32)
    r["z_i"] = np.asarray(scs, dtype=np.int32) * 5
    r["spin_freq"] = np.asarray(scs, dtype=np.uint32) + 10000
    return r


@pytest.fixture
def sim():
    a = SimBoard(regs_a, DT_BOARD_A)
    b = SimBoard(regs_b, DT_BOARD_B)
    yield a, b
    a.close()
    b.close()


# --------------------------------------------------------------------------- #
# (a) K-solve unit tests
# --------------------------------------------------------------------------- #
def test_dtypes_match_frozen_contract():
    # INTERFACES §3/§4: record widths are 7 words (A) and 6 words (B).
    assert DT_BOARD_A.itemsize == 7 * 4
    assert DT_BOARD_B.itemsize == 6 * 4
    assert AXES == ("x", "y", "z", "spin")


def test_k_solve_diagonal_default():
    K = load_coupling_matrix(path=None)          # no calibration present
    assert K.shape == (4, 4)
    assert np.allclose(K, np.eye(4))
    # Diagonal K decouples: a per-axis error maps only to its own delta.
    error = np.array([100.0, 200.0, 300.0, 400.0])
    delta = K.dot(error)
    assert np.allclose(delta, error)


def test_k_solve_loads_offdiagonal_from_calibration(tmp_path):
    # WP-CALIB trap_calibration.npz supplies a known 2-axis (x<-y) coupling.
    cal = tmp_path / "trap_calibration.npz"
    Kfile = np.eye(4)
    Kfile[0, 1] = 0.5           # y error couples into x
    Kfile[3, 3] = 7.0           # a bogus diagonal in the file must be ignored
    np.savez(str(cal), K=Kfile)

    K = load_coupling_matrix(path=str(cal))
    # diagonal stays the host default (1.0); only the off-diagonal is adopted.
    assert np.allclose(np.diag(K), np.ones(4))
    assert K[0, 1] == 0.5
    # Cross term only: an error purely on y produces an x delta.
    delta = K.dot(np.array([0.0, 200.0, 0.0, 0.0]))
    assert delta[0] == pytest.approx(100.0)      # 0.5 * 200
    assert delta[1] == pytest.approx(200.0)      # own diagonal


def test_k_solve_applies_coupling_to_setpoints(sim):
    a, b = sim
    # Inject measurements: x is 100 below target, y is 200 below; z/spin on target.
    a.fake.set_input(regs_a.REGISTERS["meas_i_x"]["offset"], 900)
    a.fake.set_input(regs_a.REGISTERS["meas_i_y"]["offset"], 800)
    b.fake.set_input(regs_b.REGISTERS["meas_i_z"]["offset"], 500)
    b.fake.set_input(regs_b.REGISTERS["freq_count_dec_spin"]["offset"], 5000)

    K = np.eye(4)
    K[0, 1] = 0.5               # y error couples into x
    loop = MIMOLoop(a.board, b.board, K=K)
    target = [1000.0, 1000.0, 500.0, 5000.0]     # errors: x=+100, y=+200, z=0, spin=0
    loop.step(target)

    # delta_x = 1*100 + 0.5*200 = 200 -> setpoint_x = 1200
    assert a.board.read("pid_setpoint_x") == 1200
    # delta_y = 1*200 -> setpoint_y = 1200
    assert a.board.read("pid_setpoint_y") == 1200
    # z on target -> written back unchanged (delta_z = 0, but x/y triggered the write).
    assert b.board.read("pid_setpoint_z") == 500
    # Spin is measurement-only: the host must NEVER write pid_setpoint_spin (the PL
    # holds the spin lock), so the register stays at its untouched reset value (0),
    # not the target (5000).
    assert b.board.read("pid_setpoint_spin") == 0


def test_step_never_writes_spin_setpoint(sim):
    """ARCH §3 / Plane 1 invariant: the host only *reads* spin (it never sits in or
    closes the spin loop -- the PL holds the spin lock). Spin must stay a valid
    coupling *input* column of K (its error can drive x/y/z deltas), but
    ``MIMOLoop.step()`` must NEVER write ``pid_setpoint_spin``.

    Regression for the bug where ``step()`` wrote every channel's setpoint
    (including spin) whenever ANY delta was nonzero, closing a host feedback loop
    on spin and fighting the PL's own spin lock.
    """
    a, b = sim
    # x, y, z measured exactly on target -> their own errors are zero.
    a.fake.set_input(regs_a.REGISTERS["meas_i_x"]["offset"], 1000)
    a.fake.set_input(regs_a.REGISTERS["meas_i_y"]["offset"], 1000)
    b.fake.set_input(regs_b.REGISTERS["meas_i_z"]["offset"], 500)
    # Spin measured well off target -> spin error is clearly nonzero.
    b.fake.set_input(regs_b.REGISTERS["freq_count_dec_spin"]["offset"], 3000)

    K = np.eye(4)
    K[3, 3] = 1.0     # spin's own diagonal term (the old bug's trigger)
    K[0, 3] = 0.1     # spin also couples into x -- a legitimate coupling INPUT
    loop = MIMOLoop(a.board, b.board, K=K)

    # Wrap every board.write so we can inspect exactly which registers got a write.
    write_log = []
    for board in (a.board, b.board):
        orig_write = board.write

        def logging_write(name, value, _orig=orig_write):
            write_log.append(name)
            return _orig(name, value)

        board.write = logging_write

    target = [1000.0, 1000.0, 500.0, 5000.0]     # spin error = 5000 - 3000 = 2000
    loop.step(target)

    # The defect: the host must never write the spin setpoint register.
    assert "pid_setpoint_spin" not in write_log
    assert b.board.read("pid_setpoint_spin") == 0    # untouched reset value

    # The fix must not disable ALL writes: x/y/z still get their setpoints,
    # and x's delta correctly includes the spin->x coupling term.
    assert "pid_setpoint_x" in write_log
    assert "pid_setpoint_y" in write_log
    assert "pid_setpoint_z" in write_log
    # delta_x = 1*0 (x error) + 0.1*2000 (spin coupling) = 200 -> setpoint_x = 1200
    assert a.board.read("pid_setpoint_x") == 1200
    assert a.board.read("pid_setpoint_y") == 1000
    assert b.board.read("pid_setpoint_z") == 500


# --------------------------------------------------------------------------- #
# (b) loop run against a simulated board: rate + drop-handshake reconciliation
# --------------------------------------------------------------------------- #
def test_loop_sustains_rate_no_undetected_loss(sim):
    a, b = sim
    loop = MIMOLoop(a.board, b.board, K=np.zeros((4, 4)))   # monitor: no setpoint writes
    loop.enable_streaming()
    assert a.board.read_field("buffer_enable", "enable") == 1
    assert b.board.read_field("buffer_enable", "enable") == 1

    requested_rate = 100.0      # Hz (Plane-2 is latency-tolerant; this is modest)
    batch = 8                   # records produced per round (< depth -> host keeps up)
    rounds = 40

    received_a, received_b = 0, 0
    all_sc_a = []
    sc = 0
    t0 = time.time()
    for _ in range(rounds):
        a.produce(make_recs_a(range(sc, sc + batch)))
        b.produce(make_recs_b(range(sc, sc + batch)))
        sc += batch
        out = loop.step([0, 0, 0, 0])
        ra, rb = out["records"]["a"], out["records"]["b"]
        received_a += len(ra)
        received_b += len(rb)
        all_sc_a.extend((ra["sample_count"] & 0x7FFFFFFF).tolist())
    elapsed = time.time() - t0

    produced = rounds * batch
    # Host kept up: every produced record was drained exactly once, in order.
    assert received_a == produced
    assert received_b == produced
    assert all_sc_a == list(range(produced))                 # contiguous, no gaps
    # No drops on either side, and the host detected no gaps.
    assert a.drop_count == 0 and b.drop_count == 0
    assert loop.drop_count["a"] == 0 and loop.drop_count["b"] == 0
    assert loop.streams["a"].host_gap_count == 0
    assert loop.streams["b"].host_gap_count == 0
    # read_count handshake reconciles with what was produced.
    assert a.board.read("buffer_read_count") == produced
    assert b.board.read("buffer_read_count") == produced

    # Throughput: the drain+handshake loop sustains well above the requested rate.
    sustained = rounds / elapsed
    assert sustained >= requested_rate, "sustained {:.1f} Hz < {:.1f} Hz".format(
        sustained, requested_rate)


def test_drop_handshake_reconciles_on_overflow(sim):
    a, _ = sim
    # Board B unused here; drive only board A into overflow.
    b_regs = regs_b
    b_sim = SimBoard(b_regs, DT_BOARD_B)
    try:
        loop = MIMOLoop(a.board, b_sim.board, K=np.zeros((4, 4)))
        loop.enable_streaming()

        # Round 1: a small batch the host drains cleanly (establishes _last_sc).
        a.produce(make_recs_a(range(0, 10)))
        out1 = loop.step([0, 0, 0, 0])
        r1 = out1["records"]["a"]
        assert len(r1) == 10
        assert loop.drop_count["a"] == 0
        assert loop.streams["a"].host_gap_count == 0
        assert a.board.read("buffer_read_count") == 10

        # Round 2: burst far more than a ring depth before the next drain -> PL drops.
        a.produce(make_recs_a(range(10, 110)))       # 100 records into a depth-64 ring
        out2 = loop.step([0, 0, 0, 0])
        r2 = out2["records"]["a"]

        produced = 110
        received = len(r1) + len(r2)
        pl_drops = loop.drop_count["a"]
        host_gaps = loop.streams["a"].host_gap_count

        # Overflow really happened, and the two independent detectors agree.
        assert pl_drops > 0
        assert host_gaps == pl_drops
        # No UNDETECTED loss: everything is either received or counted as a drop.
        assert received + pl_drops == produced
        # The host consumed up to the latest write; handshake wrote it back.
        assert loop.streams["a"].consumed == produced
        assert a.board.read("buffer_read_count") == produced
        # The records returned are the most-recent depth-worth, still contiguous.
        assert len(r2) == DEPTH
        got = (r2["sample_count"] & 0x7FFFFFFF).tolist()
        assert got == list(range(produced - DEPTH, produced))
    finally:
        b_sim.close()
