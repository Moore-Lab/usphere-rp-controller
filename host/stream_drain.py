"""stream_drain.py — drain the on-PL streaming ring buffer into typed records.

WP-DAQ, INTERFACES §3/§4/§5.

The PL writes one fixed-size record per measurement gate (10 kSa/s) into a
circular BRAM.  This module reads the buffer control registers by name (via an
`rp_optomech.BoardSession`), pulls the raw 32-bit words back over the daemon's
`RB` block-read, and reinterprets them as a numpy structured array using the
**frozen** record dtypes from INTERFACES §4.

The record dtypes are packed little-endian; 16-bit sub-fields occupy the low/high
halves of a 32-bit word (§3), so a straight little-endian byte view of the raw
words reproduces the contract exactly.  `sample_count` bit 31 is the sync flag.

Nothing here touches hardware directly — it only speaks the daemon line protocol
through the supplied BoardSession, so it is exercised against the framework's
in-process fake daemon in the tests.
"""

from __future__ import annotations

import numpy as np

# --- Frozen record dtypes (INTERFACES §4; must match §3 byte layout exactly) ---

DT_BOARD_A = np.dtype([
    ("x_i", "<i4"), ("x_q", "<i4"), ("x_mag", "<u2"), ("x_drive", "<i2"),
    ("y_i", "<i4"), ("y_q", "<i4"), ("y_mag", "<u2"), ("y_drive", "<i2"),
    ("sample_count", "<u4"),
])  # itemsize 28 -> words_per_record 7

DT_BOARD_B = np.dtype([
    ("z_i", "<i4"), ("z_q", "<i4"), ("z_mag", "<u2"), ("z_drive", "<i2"),
    ("spin_freq", "<u4"), ("spin_amp", "<u2"), ("spin_drive", "<i2"),
    ("sample_count", "<u4"),
])  # itemsize 24 -> words_per_record 6

SYNC_FLAG_MASK = 0x80000000
COUNT_MASK = 0x7FFFFFFF


def records_from_words(words, dtype):
    """Reinterpret a flat sequence of little-endian 32-bit words as `dtype`.

    `words` is any iterable of ints (as returned by `BoardSession.read_bram`).
    Trailing words that do not complete a record are dropped.  Returns a 1-D
    structured array with `len == n_records`.
    """
    wpr = dtype.itemsize // 4
    arr = np.ascontiguousarray(np.asarray(list(words), dtype="<u4"))
    n = arr.size // wpr
    if n == 0:
        return np.empty(0, dtype=dtype)
    return arr[: n * wpr].reshape(-1).view(dtype)


class RecordStream:
    """Name-addressed drain of one board's circular streaming buffer.

    Parameters
    ----------
    board : rp_optomech.BoardSession
        Live session to the board's daemon.
    dtype : np.dtype
        DT_BOARD_A or DT_BOARD_B — one record's frozen layout.
    sbuf_base : int
        BRAM base offset the daemon's `RB` command addresses (default 0x0; the
        daemon maps the BRAM region, so offsets are relative to that region).
    """

    def __init__(self, board, dtype, sbuf_base=0x0):
        self.b = board
        self.dtype = dtype
        self.wpr = dtype.itemsize // 4
        self.sbuf_base = sbuf_base
        depth = board.read("buffer_depth") if "buffer_depth" in board._meta else 0
        self.depth = depth or 1024
        # Resume from whatever the board already recorded as consumed.
        self.consumed = board.read("buffer_read_count") if \
            "buffer_read_count" in board._meta else 0
        self.pl_drop_count = 0          # authoritative PL drop counter (§3)
        self.host_gap_count = 0         # host-side sample_count-gap detections (§4)
        self._last_count = None         # last masked sample_count seen (cross-drain)

    # --- buffer enable/disable ---

    def enable(self):
        self.b.write("buffer_enable", 1)

    def disable(self):
        self.b.write("buffer_enable", 0)

    # --- drain ---

    def _read_all_slots(self):
        total_words = self.depth * self.wpr
        raw = np.asarray(self.b.read_bram(self.sbuf_base, total_words), dtype="<u4")
        return raw.reshape(self.depth, self.wpr)

    def drain(self):
        """Pull every record written since the last drain.

        Returns the new records as a structured array of `self.dtype` (possibly
        empty), writes the drain handshake (`buffer_read_count`), refreshes the
        authoritative PL `buffer_drop_count`, and updates host-side gap counting
        from the `sample_count` stride (§4).
        """
        write_count = self.b.read("buffer_write_count")
        n_new = write_count - self.consumed
        if n_new <= 0:
            # Still refresh the authoritative drop counter.
            self.pl_drop_count = self.b.read("buffer_drop_count")
            return np.empty(0, dtype=self.dtype)

        # If the host fell more than `depth` behind, the oldest records were
        # overwritten in place; we can only recover the most-recent `depth`.
        if n_new > self.depth:
            n_new = self.depth

        wp = self.b.read("buffer_write_ptr") % self.depth
        slots = self._read_all_slots()
        start = (wp - n_new) % self.depth
        if start < wp:
            sel = slots[start:wp]
        else:  # wrapped
            sel = np.concatenate([slots[start:], slots[:wp]], axis=0)

        recs = records_from_words(np.ascontiguousarray(sel).reshape(-1), self.dtype)

        # Handshake + authoritative PL drop count (§3/§4).
        self.consumed = write_count
        self.b.write("buffer_read_count", self.consumed & 0xFFFFFFFF)
        self.pl_drop_count = self.b.read("buffer_drop_count")

        # Host-side gap detection: masked sample_count should advance by 1/record.
        self._detect_gaps(recs)
        return recs

    def _detect_gaps(self, recs):
        if len(recs) == 0:
            return
        counts = (recs["sample_count"].astype(np.int64) & COUNT_MASK)
        seq = counts
        if self._last_count is not None:
            seq = np.concatenate([[self._last_count], counts])
        diffs = np.diff(seq)
        # Any positive step beyond the expected stride of 1 is a dropped span.
        # (Non-positive diffs are the sync-reset restart, counted separately by
        # the PL; they are not host gaps.)
        self.host_gap_count += int(np.sum(np.maximum(diffs - 1, 0) * (diffs > 0)))
        self._last_count = int(counts[-1])
