"""WP-DAQ acceptance: the two data paths into a run's HDF5 (INTERFACES §4/§5).

Hardware-free.  The bulk streamer is driven from synthetic FIFO words and, for
the full path, against the framework's in-process fake daemon; the scalar plugin
is exercised in SIM mode and against fake daemons preloaded with the generated
board register maps.

Run:
  export PATH="/c/.../Python39:$PATH"
  PYTHONPATH=".../red-pitiya-feedback-controller/host" \
      python -m pytest host/tests/test_streamer.py -q
"""

import sys
from pathlib import Path

import numpy as np
import pytest

# --- path wiring (relative to the worktree layout) ---------------------------
_HERE = Path(__file__).resolve()
_HOST_DIR = _HERE.parents[1]              # host/
_REPO = _HERE.parents[2]                  # usphere-feedback-controller/ (or the isolated worktree)
_FPGA_A = _REPO / "fpga" / "board_a"
_FPGA_B = _REPO / "fpga" / "board_b"

for _p in (_HOST_DIR, _FPGA_A, _FPGA_B):
    if str(_p) not in sys.path:
        sys.path.insert(0, str(_p))

# The RP_FEEDBACK scalar plugin (daq_rp_feedback + daq_core) lives in the usphere-DAQ repo,
# not here. Best-effort: add it from the isolated-build worktree (../daq-plugin) or the sibling
# usphere-DAQ checkout (../usphere-DAQ). If not importable, the plugin tests below skip — they
# are exercised in usphere-DAQ.
for _cand in (_HERE.parents[3] / "daq-plugin", _REPO.parent / "usphere-DAQ"):
    if (_cand / "daq_rp_feedback.py").exists() and str(_cand) not in sys.path:
        sys.path.insert(0, str(_cand))

# rp_optomech is on PYTHONPATH; locate its bundled fake daemon.
import rp_optomech  # noqa: E402
_FAKE_TESTS = Path(rp_optomech.__file__).parent / "tests"
if str(_FAKE_TESTS) not in sys.path:
    sys.path.insert(0, str(_FAKE_TESTS))

from fake_daemon import FakeDaemon                     # noqa: E402
from rp_optomech.board import BoardSession             # noqa: E402

import registers_board_a as regs_a                     # noqa: E402
import registers_board_b as regs_b                     # noqa: E402

from stream_drain import (                             # noqa: E402
    DT_BOARD_A, DT_BOARD_B, records_from_words, RecordStream, COUNT_MASK,
)
from hdf5_streamer import HDF5Streamer, GROUP_PATH     # noqa: E402
import h5py                                            # noqa: E402
try:
    import daq_rp_feedback as plugin                   # noqa: E402
except ImportError:
    plugin = None

_needs_plugin = pytest.mark.skipif(
    plugin is None,
    reason="daq_rp_feedback lives in the usphere-DAQ repo (branch wp/WP-DAQ); "
           "not present in usphere-feedback-controller — plugin tests run there.",
)


# ---------------------------------------------------------------------------
# Fixtures / helpers
# ---------------------------------------------------------------------------

def _sample_records_a(n=3):
    recs = np.zeros(n, dtype=DT_BOARD_A)
    for i in range(n):
        sc = i + 1
        if i == 0:
            sc |= 0x80000000  # sync flag on the first record after a sync_reset
        recs[i] = (100 + i, -(200 + i), 300 + i, -(4 + i),
                   500 + i, -(600 + i), 700 + i, -(8 + i), sc)
    return recs


def _sample_records_b(n=2):
    recs = np.zeros(n, dtype=DT_BOARD_B)
    for i in range(n):
        recs[i] = (10 + i, -(20 + i), 30 + i, -(1 + i),
                   40000 + i, 50 + i, -(2 + i), i + 1)
    return recs


def _words(recs):
    """The record array as the flat little-endian uint32 words the FIFO holds."""
    return list(np.ascontiguousarray(recs).view("<u4"))


# ---------------------------------------------------------------------------
# (1) Bulk streamer: synthetic FIFO words -> frozen dtypes
# ---------------------------------------------------------------------------

def test_words_roundtrip_board_a():
    recs = _sample_records_a()
    out = records_from_words(_words(recs), DT_BOARD_A)
    assert out.dtype == DT_BOARD_A
    assert out.dtype.itemsize == 28 and out.dtype.itemsize // 4 == 7
    assert out.tolist() == recs.tolist()
    # 16-bit sub-fields unpacked from the low/high halves correctly
    assert out["x_mag"][0] == 300 and out["x_drive"][0] == -4
    # sync flag preserved in the MSB of sample_count
    assert out["sample_count"][0] & 0x80000000
    assert (out["sample_count"][0] & COUNT_MASK) == 1


def test_words_roundtrip_board_b():
    recs = _sample_records_b()
    out = records_from_words(_words(recs), DT_BOARD_B)
    assert out.dtype == DT_BOARD_B
    assert out.dtype.itemsize == 24 and out.dtype.itemsize // 4 == 6
    assert out.tolist() == recs.tolist()
    assert out["spin_freq"][0] == 40000 and out["spin_amp"][0] == 50


def test_partial_trailing_words_dropped():
    recs = _sample_records_a(2)
    words = _words(recs)[:-3]  # chop a partial record
    out = records_from_words(words, DT_BOARD_A)
    assert len(out) == 1
    assert out.tolist() == recs[:1].tolist()


# ---------------------------------------------------------------------------
# (1) Bulk streamer: records -> chunked HDF5 datasets with required attrs
# ---------------------------------------------------------------------------

def test_hdf5_datasets_and_attrs(tmp_path):
    recs_a = _sample_records_a()
    recs_b = _sample_records_b()
    path = tmp_path / "run_0.h5"

    with HDF5Streamer(path, run_start_unix=1_700_000_000.5, gate_hz=10_000.0) as st:
        st.append("board_a", recs_a)
        st.append("board_b", recs_b)
        # a second append must extend the chunked dataset, not overwrite it
        st.append("board_a", _sample_records_a(1))

    with h5py.File(path, "r") as f:
        ds_a = f[f"{GROUP_PATH}/board_a"]
        ds_b = f[f"{GROUP_PATH}/board_b"]

        # frozen dtypes preserved on disk
        assert ds_a.dtype == DT_BOARD_A
        assert ds_b.dtype == DT_BOARD_B
        # chunked + extensible
        assert ds_a.chunks is not None
        assert ds_a.maxshape == (None,)
        # appended lengths
        assert ds_a.shape[0] == len(recs_a) + 1
        assert ds_b.shape[0] == len(recs_b)
        # data round-trips
        assert ds_a[:len(recs_a)].tolist() == recs_a.tolist()
        assert ds_b[...].tolist() == recs_b.tolist()

        for ds, bid in ((ds_a, "board_a"), (ds_b, "board_b")):
            assert float(ds.attrs["run_start_unix"]) == 1_700_000_000.5
            assert float(ds.attrs["gate_hz"]) == 10_000.0
            assert str(ds.attrs["board_id"]) == bid
            assert "sample_count_start" in ds.attrs
        # sample_count_start = masked count of the first record (sync flag off)
        assert int(ds_a.attrs["sample_count_start"]) == 1


def test_append_dtype_mismatch_rejected(tmp_path):
    path = tmp_path / "run_mismatch.h5"
    with HDF5Streamer(path) as st:
        st.append("board_a", _sample_records_a(1))
        with pytest.raises(TypeError):
            st.append("board_a", _sample_records_b(1))  # wrong dtype into board_a


# ---------------------------------------------------------------------------
# (1) Bulk streamer: full drain path against the fake daemon
# ---------------------------------------------------------------------------

def _preload_bram(fake, recs, sbuf_base=0x0):
    wpr = recs.dtype.itemsize // 4
    words = _words(recs)
    for slot in range(len(recs)):
        for w in range(wpr):
            fake.set_bram(sbuf_base + (slot * wpr + w) * 4, int(words[slot * wpr + w]))


def test_record_stream_drain_and_handshake(tmp_path):
    fake = FakeDaemon(regs_a)
    b = BoardSession("127.0.0.1", regs_a, port=fake.port, start=False)
    try:
        recs = _sample_records_a(2)
        _preload_bram(fake, recs)
        fake.set_input(regs_a.REGISTERS["buffer_write_ptr"]["offset"], 2)
        fake.set_input(regs_a.REGISTERS["buffer_write_count"]["offset"], 2)
        fake.set_input(regs_a.REGISTERS["buffer_drop_count"]["offset"], 4)

        rs = RecordStream(b, DT_BOARD_A, sbuf_base=0x0)
        assert rs.depth == 0x400
        out = rs.drain()

        assert out.dtype == DT_BOARD_A
        assert out.tolist() == recs.tolist()
        # drain handshake: host wrote the consumed total back to the board (§4)
        assert b.read("buffer_read_count") == 2
        assert rs.consumed == 2
        # authoritative PL drop counter surfaced
        assert rs.pl_drop_count == 4

        # a second drain with nothing new returns empty
        assert len(rs.drain()) == 0

        # and the drained records land in the run HDF5
        path = tmp_path / "run_drain.h5"
        with HDF5Streamer(path) as st:
            st.append("board_a", out)
        with h5py.File(path, "r") as f:
            assert f[f"{GROUP_PATH}/board_a"][...].tolist() == recs.tolist()
    finally:
        b.close()
        fake.close()


# ---------------------------------------------------------------------------
# (2) Scalar plugin: protocol, SIM mode, and live read against fake daemons
# ---------------------------------------------------------------------------

_EXPECTED_KEYS = {
    "spin_freq_hz", "x_mag", "y_mag", "z_mag",
    "x_locked", "y_locked", "z_locked", "spin_locked",
    "drop_count_a", "drop_count_b",
}


@_needs_plugin
def test_plugin_protocol_surface():
    assert plugin.MODULE_NAME == "RP_FEEDBACK"
    assert isinstance(plugin.DEVICE_NAME, str) and plugin.DEVICE_NAME
    assert set(plugin.DEFAULTS) == _EXPECTED_KEYS
    keys = {f["key"] for f in plugin.CONFIG_FIELDS}
    # daemon host/port for both boards must be configurable
    assert {"host_a", "port_a", "host_b", "port_b"} <= keys


@_needs_plugin
def test_plugin_registered_in_daq_core():
    import daq_core
    assert "daq_rp_feedback" in daq_core._PLUGIN_MODULES


@_needs_plugin
def test_plugin_sim_mode_returns_zero_dict():
    cfg = {f["key"]: f["default"] for f in plugin.CONFIG_FIELDS}
    cfg["simulate"] = "true"
    values = plugin.read(cfg)
    assert set(values) == _EXPECTED_KEYS
    assert all(v == 0.0 for v in values.values())
    ok, msg = plugin.test(cfg)
    assert ok is True and isinstance(msg, str)


@_needs_plugin
def test_plugin_unreachable_returns_zero_dict():
    # simulate off, but no daemon at these ports -> every scalar 0.0, no raise
    cfg = {
        "host_a": "127.0.0.1", "port_a": "1",
        "host_b": "127.0.0.1", "port_b": "2",
        "simulate": "false",
    }
    values = plugin.read(cfg)
    assert set(values) == _EXPECTED_KEYS
    assert all(v == 0.0 for v in values.values())
    ok, msg = plugin.test(cfg)
    assert ok is False and isinstance(msg, str)


@_needs_plugin
def test_plugin_reads_live_scalars():
    fake_a = FakeDaemon(regs_a)
    fake_b = FakeDaemon(regs_b)
    try:
        # Board A injected inputs
        fake_a.set_input(regs_a.REGISTERS["meas_mag_x"]["offset"], 111)
        fake_a.set_input(regs_a.REGISTERS["meas_mag_y"]["offset"], 222)
        fake_a.set_input(regs_a.REGISTERS["buffer_drop_count"]["offset"], 5)
        # control: pid_enable_x=1 (bit3), pid_enable_y=0; keep sys_enable reset bit
        fake_a.set_input(regs_a.REGISTERS["control"]["offset"], 0x1 | 0x8)

        # Board B injected inputs
        fake_b.set_input(regs_b.REGISTERS["meas_mag_z"]["offset"], 333)
        fake_b.set_input(regs_b.REGISTERS["freq_count_dec_spin"]["offset"], 44444)
        fake_b.set_input(regs_b.REGISTERS["buffer_drop_count"]["offset"], 7)
        fake_b.set_input(regs_b.REGISTERS["control"]["offset"], 0x1 | 0x8)  # pid_enable_z
        fake_b.set_input(regs_b.REGISTERS["lock_status_spin"]["offset"], 0x1)  # locked

        cfg = {
            "host_a": "127.0.0.1", "port_a": str(fake_a.port),
            "host_b": "127.0.0.1", "port_b": str(fake_b.port),
            "simulate": "false",
        }
        v = plugin.read(cfg)
        assert set(v) == _EXPECTED_KEYS
        assert v["x_mag"] == 111.0
        assert v["y_mag"] == 222.0
        assert v["z_mag"] == 333.0
        assert v["spin_freq_hz"] == 44444.0
        assert v["x_locked"] == 1.0
        assert v["y_locked"] == 0.0
        assert v["z_locked"] == 1.0
        assert v["spin_locked"] == 1.0
        assert v["drop_count_a"] == 5.0
        assert v["drop_count_b"] == 7.0

        ok, msg = plugin.test(cfg)
        assert ok is True
        assert "spin=" in msg
    finally:
        fake_a.close()
        fake_b.close()
