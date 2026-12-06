# Changelog

## 0.1.0 — 2026-12-06

- NUT 2.8.1 in Docker for the Hikvision DS-UPS2000 (Richcomm bridge, USB `0925:1234`) on ZimaOS: `nutdrv_qx` with the `armac` subdriver, `upsd`, `upsmon`.
- Clean shutdown of the ZimaBoard after `ONBATT_SHUTDOWN_AFTER` seconds on battery or at low battery, through `nsenter` into the host's PID 1.
- `shutdown.return` before the host goes down, so the UPS cycles its output and the board boots again when mains returns.
- `DRY_RUN` mode, `probe.sh` to find the working subdriver, `start.sh` with `settings.env` kept on the Zima, `ship.sh` to copy a new version from the Mac.
- Simulated end to end with `dummy-ups` in a cloud sandbox; not yet run against the real UPS.
