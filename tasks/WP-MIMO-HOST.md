# WP-MIMO-HOST — Host MIMO coupling loop

**Repo:** usphere-feedback-controller · **Branch:** `wp/WP-MIMO-HOST` · **Status:** docs/STATUS.md
**Owns (exclusive):** `host/mimo_loop.py`, `host/tests/test_mimo_loop.py`.
**Depends on (must be `done`):** WP-SPEC, WP-FIFO. *(Runs in parallel with WP-BD-A/B.)*

## Objective
Implement the Plane-2 host loop (ARCH §3): connect both boards via `rp_optomech.BoardSession`, drain
their streaming buffers, apply a **4×4 coupling matrix K** over `[x, y, z, spin]`, and write per-axis
setpoints. Include the drop handshake (INTERFACES §4): write `buffer_read_count`, read
`buffer_drop_count`, log host-side `sample_count` gaps. Ship `K` diagonal by default; load
off-diagonal terms from `trap_calibration.npz` (WP-CALIB) when present.

## Interfaces consumed
INTERFACES §4 (`StreamReader` dtypes, `FeedbackController(K)` axis order, drop handshake), §1 (setpoint
registers). Reuses `rp_optomech` (`BoardSession`, `StreamReader`, `FeedbackController`, daemon).

## Interfaces provided
The running MIMO controller other host tooling and the SIMPLE-AI driver can invoke.

## Acceptance check (executable)
```
pytest host/tests/test_mimo_loop.py
```
Pass = a K-solve unit test (diagonal + a known 2-axis coupling) + a loop run against a simulated /
loopback board sustaining ≥ the requested rate with the drop handshake reconciling (no undetected loss).

## Notes / gotchas
Latency-tolerant by design (CoM damping ~ seconds). Do not put the spin lock inside this loop — read
spin frequency as a measurement; the PL holds the lock (ARCH §3).

## Progress log
- (append)
