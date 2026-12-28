# Changelog

## 0.5.0 — 2026-12-28

- A UPS that hangs on USB is brought back by the Zima itself. When it does not answer for 20 s but is still on the USB bus, `upssched-cmd.sh` stops the driver, resets that one USB device and starts the driver again; a second try comes before the alert at 2 minutes, further ones every 15 minutes. The UPS counts as back only after a minute of answers, and after three resets within an hour it is not reset before the alert, so one that keeps hanging is still reported. With a slow driver the alert can come up to a minute later than 2 minutes. No reset while on battery, or unless `ups.conf` names the UPS's `vendorid` and `productid` and exactly one such device is on the bus. What it did, or why not, is in the log (`journalctl -t zima-nut`).
- After a boot the 2 minutes of silence count from the end of the 5 minutes NUT may take, so the alert can come up to 7 minutes after the boot instead of 5.
- Why: on 2026-12-28 the UPS went silent twice, 8 s after a disk in the same USB enclosure was plugged into the port next to it. The first time a restart of the driver alone failed (`Device not supported`) and the cable had to be replugged; the second time these steps, done by hand, brought it back.
- The alert for a UPS that is on the bus but silent now says to replug its USB cable.

## 0.4.0 — 2026-12-26

- The UPS under watch: no answer from it for 2 minutes and healthchecks.io alerts, once, saying whether the UPS is on the USB bus (its cable, or NUT); back for a minute, and the self-check runs and reports. Until now a pulled USB cable showed only in the daily self-check, and in a power cut the Zima would have gone down with the battery. A restart of NUT and the first 5 minutes after a boot are not news; with no internet it is tried every minute for as long as the UPS is gone (back before the internet is: only the log has it).
- Every outage of a minute or more is kept in `battery-runs`: start, length, charge at both ends, load. A battery that runs down twice as fast as before, or one and a half times as fast twice in a row, is reported once, and `install.sh --check` notes it. `upssched-cmd.sh new-battery` after replacing the battery.
- `WATCH_ALERT` in `settings.env` (1 by default, added on upgrade): 0 keeps both to the log and to files (`/run/zima-nut-gone`, `upssched-cmd.sh battery`) for a setup where something else does the telling.
- `install.sh` makes sure upsmon passes `COMMBAD` and `COMMOK` to upssched.
- When the Zima shuts down has not changed.
- Checked with a stand-in for NUT; on the hardware (2026-12-26) only what NUT itself does was measured: stale data 8 s after the cable is pulled, 77 % instead of 100 % within seconds of losing mains.

## 0.3.2 — 2026-12-25

- `poweroff.sh` no longer logs `UPS will cut its outlets` when the driver reported `shutdown.return` as failed. `upscmd -w` exits 0 on `ERR FAILED`, and the script looked only at the exit code. The log now says the UPS did not confirm the command and quotes the answer; a command that upsd did not take at all is logged with its reason too. What the Zima does is unchanged: the command is sent once and the Zima powers off either way.
- README: the first real long outage (2026-12-25), and what the UPS should power besides the Zima: without the router no alert leaves the house.

## 0.3.1 — 2026-12-19

- `poweroff.sh` powers the Zima off even when `settings.env` is missing or unreadable, with the default delays: `/bin/sh` used to exit on the failed `.` before any power-off, leaving the Zima running on battery. `install.sh --check` now names a missing `settings.env` itself (it used to show only through `poweroff.sh --check` failing), so the self-check still repairs it.
- README: the `--check` line of a first install and the time to the outlet cut (`UPS_OFFDELAY`, 60 s by default, not 2 minutes) match the scripts.
- CI: the `secrets` job takes `morgunovtech/ci` v0.3.1.

## 0.3.0 — 2026-12-07

- ZimaOS module: `zima-nut.raw`, a systemd-sysext image for `zpkg install`, attached to every release by CI (`build.sh`, `.github/workflows/module.yml`). It carries the scripts read-only in `/usr/share/zima-nut`; its `zima-nut.service`, which zpkg starts, runs `install.sh --deploy`: copies them to `/DATA/AppData/zima-nut` and installs from there, so removing the module leaves a working setup. One image for amd64 and arm64, the same bytes from the same commit.
- `install.sh --deploy` installs in full on a new version, a first install or one after `--uninstall`, and only heals otherwise. `--heal` copies the scripts of a module newer than the ones in `/DATA/AppData/zima-nut` (`VERSION`, which `ship.sh` packs too), so a module upgrade lands even if its service did not run, and a version shipped by hand is never replaced by an older module. A run that `--deploy` or `--heal` hands over to keeps the install lock, so a waiting `--uninstall` comes after it.
- The release workflow publishes a new release only once `zima-nut.raw` is in it.
- README: install with zpkg, the image checked against its `.sha256` in a folder of root's own; the copy with `ship.sh` stays for those who do not use it, and now goes through `install.sh --deploy` from an unpacked folder, so the scripts never change under a running self-check.
- Tested on the hardware (ZimaOS 1.8.1): `zpkg install` over a hand install (zpkg starts `zima-nut.service`), `--heal` taking a new module version, a reboot with `--check` all ok, `--uninstall` + `zpkg remove` giving back the ZimaOS files, and `zpkg install` again.

## 0.2.1 — 2026-12-07

- README: the Security section no longer describes a ZimaOS weakness that is now reported to IceWhale privately; it keeps the advice to keep port 3493 inside the home network.
- CLAUDE.md: SSH to the Zima is by key only; root still goes through `sudo -i` in tmux.

## 0.2.0 — 2026-12-06

- Dropped the Docker container: ZimaOS 1.8.0 already runs NUT 2.8.4 for this UPS (USB `0665:5161`, `nutdrv_qx`), and a container cannot claim the USB device the host's driver holds. `Dockerfile`, `entrypoint.sh`, `probe.sh`, `start.sh` and `host-poweroff.sh` are gone. Coming from 0.1.0: `docker rm -f zima-nut` before `install.sh`, so the old container does not hold the UPS.
- `install.sh` plugs into ZimaOS's NUT: upsd user `zimanut`, `SHUTDOWNCMD` → `poweroff.sh`, `CMDSCRIPT` → `upssched-cmd.sh`, originals kept in `backup/`; `--check` and `--uninstall`.
- Shutdown at `CHARGE_LOW` % on battery (default 30) or after `ONBATT_MAX_MIN` minutes on battery (default 20), instead of ZimaOS's fixed 5 minutes; LB still shuts down at once.
- `poweroff.sh` sends `shutdown.return` before `poweroff`. ZimaOS's own `nutshutdown` hook never does: it runs after the `/etc` overlay holding the UPS config is unmounted.
- Self-check: `zima-nut-check.timer` runs `install.sh --heal` 5 min after boot and daily, reinstalls what a ZimaOS update rewrote, and reports to healthchecks.io (`HC_PING_URL`), which also alerts when the reports stop.
- `poweroff.sh` still sends `shutdown.return` when the UPS rejects the delays, with the driver's own delays.
- The charge watcher retries a failed status read instead of stopping for the rest of the outage.
- The self-check keeps the `/etc/ups.conf` that worked and puts it back if the UPS stops answering after the file changed.
- `install.sh` adds settings missing from an older `settings.env`, backs up all originals or none, and writes `/etc/upsd.users` with owner-only permissions from the start.
- `install.sh` makes sure upsmon hands `ONBATT` and `ONLINE` to upssched (`NOTIFYCMD`, `NOTIFYFLAG … EXEC`), and `--check` fails without them or without the `ONBATT` rule; `/etc/upssched.conf` is written whole, then moved into place.
- `poweroff.sh` sends `shutdown.return` only when the UPS confirms `OB`, checked again right before the command; with no status at all it powers off without a UPS command.
- `install.sh` reads `NOTIFYFLAG`/`NOTIFYCMD` by field, so a trailing comment or `IGNORE` no longer passes the check; it rewrites such a line with `EXEC` and the flags that were there.
- The charge watcher retries when upsmon does not take the forced shutdown, waits for the lock instead of giving up, and the outage start is written atomically.
- The time backstop counts from the start of the current outage, not from when the watcher started: mains coming back and going again between two polls starts the count anew.
- `--uninstall` waits for a running self-check and stops it from installing again; a `/etc/ups.conf` the self-check replaced is kept in `ups.conf.replaced`.
- Found on the hardware: when mains returns between `shutdown.return` and the cut, the DS-UPS2000 still cuts its outlets and keeps them off until its button is pressed (with `ups.delay.start` 180 and 0 alike). `poweroff.sh` now reboots instead when mains is already back, and `UPS_OFFDELAY` defaults to 60 s instead of 120, which shortens that window.
- `ship.sh` copies into `/tmp/zima-nut` on the Zima, a folder private to the SSH user (the home folder `/DATA` is root's), and takes the host as an argument.
- `install.sh` keeps its staging copy of `/etc/upsmon.conf` and `settings.env` (it holds `HC_PING_URL`) private; `--uninstall` stops a running charge watcher and fails if NUT does not restart; a restarted upsmon no longer moves the start of the outage the time backstop counts from.
- README in English with a Russian twin, MIT license, CI with gitleaks and shellcheck, Dependabot for the Actions.
- Tested on the hardware: the forced shutdown, the outlets cut `UPS_OFFDELAY` seconds later, the router and the Zima booting by themselves when mains returned; the update to ZimaOS 1.8.1 kept the setup, and the self-check repaired a broken `SHUTDOWNCMD`.

## 0.1.0 — 2026-12-06

- NUT 2.8.1 in Docker for the Hikvision DS-UPS2000 (Richcomm bridge, USB `0925:1234`) on ZimaOS: `nutdrv_qx` with the `armac` subdriver, `upsd`, `upsmon`.
- Clean shutdown of the ZimaBoard after `ONBATT_SHUTDOWN_AFTER` seconds on battery or at low battery, through `nsenter` into the host's PID 1.
- `shutdown.return` before the host goes down, so the UPS cycles its output and the board boots again when mains returns.
- `DRY_RUN` mode, `probe.sh` to find the working subdriver, `start.sh` with `settings.env` kept on the Zima, `ship.sh` to copy a new version from the Mac.
- Simulated end to end with `dummy-ups` in a cloud sandbox; not yet run against the real UPS.
