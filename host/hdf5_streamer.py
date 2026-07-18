"""hdf5_streamer.py — append the RP bulk stream into a run's HDF5 file.

WP-DAQ, INTERFACES §5.

This is the *bulk* data path (the second path being the thin scalar plugin in
usphere-DAQ).  It writes the per-board record streams as chunked, extensible
time-series datasets under ``/beads/rp_stream/`` so they land in the **same run
file** as the NI-6363 channels and can be aligned at the ms level via the shared
``run_start_unix`` timestamp — there is no hardware sync line to the NI card.

Datasets (dtypes frozen in INTERFACES §4):
    /beads/rp_stream/board_a   dtype DT_BOARD_A   (7 words / 28 bytes per record)
    /beads/rp_stream/board_b   dtype DT_BOARD_B   (6 words / 24 bytes per record)

Per-dataset attrs (INTERFACES §5):
    run_start_unix      float   Unix time at run start (NI-6363 alignment anchor)
    gate_hz             float   record/gate rate (10 kSa/s nominal)
    board_id            str     "board_a" | "board_b"
    sample_count_start  int     masked sample_count of the first appended record
"""

from __future__ import annotations

import time
from pathlib import Path

import h5py
import numpy as np

from stream_drain import COUNT_MASK

GROUP_PATH = "beads/rp_stream"
DEFAULT_GATE_HZ = 10_000.0
_CHUNK_RECORDS = 1024


class HDF5Streamer:
    """Owns one run's HDF5 file and appends per-board RP stream records.

    A dataset for a board is created lazily on the first non-empty append, so
    ``sample_count_start`` records the true first sample of that board's stream.
    """

    def __init__(self, filepath, run_start_unix=None, gate_hz=DEFAULT_GATE_HZ,
                 mode="a"):
        self.filepath = str(filepath)
        self.run_start_unix = float(run_start_unix) if run_start_unix is not None \
            else time.time()
        self.gate_hz = float(gate_hz)
        self.f = h5py.File(self.filepath, mode)
        self.grp = self.f.require_group(GROUP_PATH)
        self._ds = {}  # board_id -> h5py.Dataset

    # --- dataset lifecycle ---

    def _dataset(self, board_id, dtype, sample_count_start):
        ds = self._ds.get(board_id)
        if ds is not None:
            return ds
        if board_id in self.grp:  # resuming an existing file
            ds = self.grp[board_id]
        else:
            ds = self.grp.create_dataset(
                board_id,
                shape=(0,),
                maxshape=(None,),
                dtype=dtype,
                chunks=(_CHUNK_RECORDS,),
                compression="gzip",
                compression_opts=1,
            )
            ds.attrs["run_start_unix"] = self.run_start_unix
            ds.attrs["gate_hz"] = self.gate_hz
            ds.attrs["board_id"] = board_id
            ds.attrs["sample_count_start"] = int(sample_count_start)
        self._ds[board_id] = ds
        return ds

    def append(self, board_id, records):
        """Append a structured-array batch of records for `board_id`.

        `records.dtype` must be the frozen dtype for that board; a mismatch with
        an already-created dataset raises ``TypeError``.
        """
        if records is None or len(records) == 0:
            return
        first_count = int(records["sample_count"][0]) & COUNT_MASK
        ds = self._dataset(board_id, records.dtype, first_count)
        if ds.dtype != records.dtype:
            raise TypeError(
                "record dtype {!r} does not match dataset {!r} dtype {!r}".format(
                    records.dtype, board_id, ds.dtype))
        n0 = ds.shape[0]
        ds.resize((n0 + len(records),))
        ds[n0:] = records

    # --- lifecycle ---

    def flush(self):
        self.f.flush()

    def close(self):
        try:
            self.f.flush()
        finally:
            self.f.close()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()
