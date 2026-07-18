"""Plane-2 host MIMO coupling loop (ARCH §3, INTERFACES §4).

Connects BOTH boards via :class:`rp_optomech.board.BoardSession`, drains their
on-PL streaming ring buffers, applies a **4x4 coupling matrix K** over the frozen
axis order ``[x, y, z, spin]``, and writes per-axis setpoints back over the daemon.

This is the *outer*, latency-tolerant loop (CoM damping times are seconds, so ~1 ms
network round-trips don't bound it). The spin lock is NOT run here: the PL holds the
spin lock; the host only *reads* spin frequency as a measurement (ARCH §3, Plane 1).

Contract highlights it honours (INTERFACES §4):
  * ``StreamReader`` record dtypes ``DT_BOARD_A`` / ``DT_BOARD_B`` (frozen, §3-exact).
  * Drop handshake: after ``recs = reader.drain()`` the host writes
    ``buffer_read_count = reader.consumed`` and reads ``buffer_drop_count``; a jump in
    ``recs['sample_count'] & 0x7FFFFFFF`` beyond the expected stride is logged as a
    host-detected gap. Two independent drop signals (PL ``drop_count`` + host gap).
  * ``FeedbackController(K)``: K is 4x4 over ``[x, y, z, spin]``; measurement vector is
    the CoM error from ``meas_*`` and spin from ``freq_count_dec``; output is
    ``pid_setpoint_<axis>`` writes for the CoM axes x/y/z ONLY. Spin stays a valid
    coupling *input* column of K (its error may drive x/y/z deltas) but is never
    written back -- the PL holds the spin lock (see module note above). v1 ships K
    diagonal + calibrated off-diagonal from WP-CALIB's ``trap_calibration.npz`` when
    present.

Reuses the framework host package (``rp_optomech``) rather than reinventing it: the
per-axis ``Channel`` (measurement read / setpoint encode / lock read) and the K math
come from ``rp_optomech.feedback``; register access from ``rp_optomech.board``.
"""

from __future__ import print_function

import logging
import os
import time

import numpy as np

from rp_optomech.feedback import Channel, FeedbackController

log = logging.getLogger("mimo_loop")

# --- frozen axis order (INTERFACES §8) -------------------------------------
AXES = ("x", "y", "z", "spin")

# --- frozen streaming record dtypes (INTERFACES §3/§4, little-endian) ------
DT_BOARD_A = np.dtype([('x_i', '<i4'), ('x_q', '<i4'), ('x_mag', '<u2'), ('x_drive', '<i2'),
                       ('y_i', '<i4'), ('y_q', '<i4'), ('y_mag', '<u2'), ('y_drive', '<i2'),
                       ('sample_count', '<u4')])
DT_BOARD_B = np.dtype([('z_i', '<i4'), ('z_q', '<i4'), ('z_mag', '<u2'), ('z_drive', '<i2'),
                       ('spin_freq', '<u4'), ('spin_amp', '<u2'), ('spin_drive', '<i2'),
                       ('sample_count', '<u4')])

SYNC_FLAG = 0x80000000
SC_MASK = 0x7FFFFFFF          # sample_count MSB is the sync flag (§3)

# Streaming BRAM AXI base (framework default; overridable per deployment).
DEFAULT_SBUF_BASE = 0x40020000


def _sign32(u):
    """Interpret a raw 32-bit register word as a signed int32."""
    u = int(u) & 0xFFFFFFFF
    return u - 0x100000000 if u & 0x80000000 else u


class BoardStream(object):
    """Drains one board's circular streaming buffer into decoded records.

    Tracks ``consumed`` = the monotonic total records the host has taken, which is
    exactly what gets written back to ``buffer_read_count`` in the drop handshake.
    Decodes raw 32-bit BRAM words into the frozen structured dtype and reports both
    the PL drop counter and host-side ``sample_count``-gap detection.
    """

    def __init__(self, board, dtype, sbuf_base=DEFAULT_SBUF_BASE):
        self.b = board
        self.dtype = dtype
        self.sbuf_base = sbuf_base
        self.words_per_record = dtype.itemsize // 4
        depth = board.read("buffer_depth") if "buffer_depth" in board._meta else 0
        self.depth = depth or 1024
        # Confirm the record width matches the PL's constant (contract sanity).
        if "buffer_words_per_record" in board._meta:
            wpr = board.read("buffer_words_per_record")
            if wpr and wpr != self.words_per_record:
                raise ValueError(
                    "record width mismatch: dtype has {} words, PL reports {}".format(
                        self.words_per_record, wpr))
        self.consumed = 0            # total records the host has drained
        self.host_gap_count = 0      # host-detected (sample_count-gap) losses
        self._last_sc = None         # last masked sample_count seen (across drains)

    def enable(self):
        self.b.write("buffer_enable", 1)

    def disable(self):
        self.b.write("buffer_enable", 0)

    def drain(self):
        """Pull every record produced since the last drain (up to a buffer's worth).

        Returns a numpy structured array (``self.dtype``) of the newly available
        records in write order. Records older than ``depth`` that the writer already
        overwrote are not returned here; the PL ``buffer_drop_count`` and host gap
        detection account for them (no *undetected* loss).
        """
        write_count = self.b.read("buffer_write_count")
        n_new = write_count - self.consumed
        if n_new <= 0:
            return np.empty(0, dtype=self.dtype)

        n_avail = min(n_new, self.depth)     # anything older was overwritten
        start = write_count - n_avail        # global index of first still-present record

        # Read only the newly-available records, not the whole ring. They are
        # contiguous in slot space but may wrap the end of the buffer -> at most two
        # block reads.
        first_slot = start % self.depth
        wpr = self.words_per_record
        seg1 = min(n_avail, self.depth - first_slot)
        words = self._read_slots(first_slot, seg1)
        if seg1 < n_avail:
            words += self._read_slots(0, n_avail - seg1)   # wrapped tail
        sel = np.asarray(words, dtype="<u4")
        recs = np.frombuffer(sel.tobytes(), dtype=self.dtype).copy()

        self._detect_gaps(recs)
        self.consumed = write_count
        return recs

    def _read_slots(self, first_slot, n_records):
        """Block-read ``n_records`` consecutive record slots starting at ``first_slot``."""
        wpr = self.words_per_record
        off = self.sbuf_base + first_slot * wpr * 4
        return self.b.read_bram(off, n_records * wpr)

    def _detect_gaps(self, recs):
        """Log host-side sample_count-stride jumps (expected stride == 1 per record).

        Walks consecutive records; for each step whose current record is NOT a sync
        reset, a stride != 1 in ``sample_count & 0x7FFFFFFF`` is a host-detected gap of
        ``stride - 1`` missed records. A record carrying the sync flag legitimately
        resets the counter and is not counted as loss.
        """
        if len(recs) == 0:
            return
        sc = (recs["sample_count"].astype(np.int64) & SC_MASK)
        sync = (recs["sample_count"].astype(np.uint32) & SYNC_FLAG) != 0
        prev = self._last_sc
        for i in range(len(recs)):
            cur = int(sc[i])
            if prev is not None and not bool(sync[i]):
                stride = cur - prev
                if stride != 1:
                    missed = stride - 1 if stride > 1 else 0
                    self.host_gap_count += missed
                    log.warning("host-detected sample_count gap: stride=%d (missed %d)",
                                stride, missed)
            prev = cur
        self._last_sc = int(sc[-1])

    def handshake(self):
        """Write back the consumed count and read the authoritative PL drop counter.

        Returns the PL ``buffer_drop_count`` (records the writer overwrote before the
        host read them). Call after :meth:`drain`.
        """
        self.b.write("buffer_read_count", self.consumed & 0xFFFFFFFF)
        return self.b.read("buffer_drop_count")


def load_coupling_matrix(path="trap_calibration.npz", diagonal=1.0):
    """Build the 4x4 coupling matrix K over ``[x, y, z, spin]``.

    Diagonal by default (no cross-axis coupling). If a WP-CALIB
    ``trap_calibration.npz`` is present, its **off-diagonal** terms are overlaid on
    the diagonal (the calibration file supplies cross-axis coupling; the diagonal
    stays the per-axis host gain). Accepts a full 4x4 under key ``K``/``coupling`` or
    an explicit off-diagonal 4x4 under ``off_diagonal``.
    """
    K = np.eye(4, dtype=float) * float(diagonal)
    if path and os.path.exists(path):
        data = np.load(path)
        arr = None
        for key in ("K", "coupling", "off_diagonal"):
            if key in getattr(data, "files", []):
                arr = np.asarray(data[key], dtype=float)
                break
        if arr is not None and arr.shape == (4, 4):
            off = arr.copy()
            np.fill_diagonal(off, 0.0)          # keep only the off-diagonal terms
            K = np.eye(4, dtype=float) * float(diagonal) + off
            log.info("loaded off-diagonal coupling from %s", path)
    return K


def build_channels(board_a, board_b):
    """Create the four control channels in the frozen order ``[x, y, z, spin]``.

    * x, y  -> Board A  (CoM error = ``meas_i_<axis>``, signed int32)
    * z     -> Board B  (CoM error = ``meas_i_z``, signed int32)
    * spin  -> Board B  (measurement = ``freq_count_dec_spin``, unsigned count)

    The CoM error the on-PL PID drives to ``pid_setpoint`` is the demodulated in-phase
    quadrature (``meas_i``); spin is the decimated cycle count (INTERFACES §4).

    The spin ``Channel`` carries a ``setpoint_reg`` (``pid_setpoint_spin``) purely so
    it can share the framework's ``Channel``/``FeedbackController`` machinery -- but
    ``MIMOLoop.step()`` never calls ``write_setpoint`` on it (see ``step()``). The PL
    holds the spin lock; the host only reads.
    """
    return [
        Channel("x", board_a, "meas_i_x", "pid_setpoint_x",
                meas_to_hz=_sign32),
        Channel("y", board_a, "meas_i_y", "pid_setpoint_y",
                meas_to_hz=_sign32),
        Channel("z", board_b, "meas_i_z", "pid_setpoint_z",
                meas_to_hz=_sign32),
        Channel("spin", board_b, "freq_count_dec_spin", "pid_setpoint_spin",
                lock_reg="lock_status_spin", meas_to_hz=lambda c: float(int(c))),
    ]


class MIMOLoop(object):
    """The Plane-2 controller: two boards, one 4x4 K, the drop handshake.

    ``board_a`` owns axes (x, y); ``board_b`` owns (z, spin). ``K`` defaults to a
    diagonal matrix; pass ``calibration`` (path to ``trap_calibration.npz``) or a
    ready 4x4 ``K`` to install cross-axis coupling.
    """

    def __init__(self, board_a, board_b, K=None, calibration="trap_calibration.npz",
                 sbuf_base=DEFAULT_SBUF_BASE):
        self.board_a = board_a
        self.board_b = board_b
        self.streams = {
            "a": BoardStream(board_a, DT_BOARD_A, sbuf_base=sbuf_base),
            "b": BoardStream(board_b, DT_BOARD_B, sbuf_base=sbuf_base),
        }
        if K is None:
            K = load_coupling_matrix(calibration)
        self.channels = build_channels(board_a, board_b)
        # Reuse the framework controller for K validation + the K@error math.
        self.fc = FeedbackController(self.channels, K=K)
        self.drop_count = {"a": 0, "b": 0}

    @property
    def K(self):
        return self.fc.K

    def enable_streaming(self):
        for s in self.streams.values():
            s.enable()

    def drain_and_reconcile(self):
        """Drain both boards, run the drop handshake, return decoded records + drops.

        Guarantees no *undetected* loss: every produced record is either returned or
        accounted for by the PL ``drop_count`` / host gap detection.
        """
        recs = {}
        for key, s in self.streams.items():
            recs[key] = s.drain()
            self.drop_count[key] = s.handshake()
        return recs

    def measurement_vector(self):
        """Read the per-axis measurement vector ``[x, y, z, spin]`` (contract §4)."""
        return np.array([c.read_measurement() for c in self.channels], dtype=float)

    def locks(self):
        return np.array([c.read_locked() for c in self.channels], dtype=bool)

    def step(self, target):
        """One outer-loop iteration: drain + handshake, then apply K and write setpoints.

        ``target`` is the per-axis setpoint target vector over ``[x, y, z, spin]``.
        Returns a dict with the decoded records, measurement/setpoint vectors, drops,
        and host gap counts for logging.

        Spin (index 3) stays in the measurement vector and remains a valid coupling
        **input** column of K (its error can drive x/y/z deltas), but the host must
        NEVER write ``pid_setpoint_spin``: the PL holds the spin lock and a host
        write here would fight it (ARCH §3, Plane 1 -- host only *reads* spin).
        Setpoint writes are therefore restricted to the CoM axes x/y/z (indices
        0,1,2); index 3 is never written.
        """
        recs = self.drain_and_reconcile()
        measured = self.measurement_vector()
        error = np.asarray(target, dtype=float) - measured
        delta = self.fc.K.dot(error)
        setpoint = np.asarray(target, dtype=float) + delta
        com_delta = delta[:3]                      # x, y, z only -- never spin
        if np.any(com_delta != 0):
            for c, sp in zip(self.channels[:3], setpoint[:3]):
                c.write_setpoint(sp)
        return dict(
            records=recs,
            measured=measured,
            setpoint=setpoint,
            drop_count=dict(self.drop_count),
            host_gaps={k: s.host_gap_count for k, s in self.streams.items()},
        )

    def run(self, target, duration_s, rate_hz=100.0, verbose=False):
        """Run the outer loop for ``duration_s`` at ``rate_hz`` (best-effort pacing).

        Latency-tolerant: if an iteration overruns the period it simply proceeds; the
        drop handshake reconciles any records produced meanwhile.
        """
        target = np.asarray(target, dtype=float)
        n_iter = max(1, int(duration_s * rate_hz))
        period = 1.0 / rate_hz
        history = []
        t0 = time.time()
        for i in range(n_iter):
            out = self.step(target)
            out["t"] = time.time() - t0
            history.append(out)
            if verbose:
                log.info("t=%.3f meas=%s drops=%s", out["t"],
                         np.array2string(out["measured"], precision=3), out["drop_count"])
            wait = (i + 1) * period - (time.time() - t0)
            if wait > 0:
                time.sleep(wait)
        return history
