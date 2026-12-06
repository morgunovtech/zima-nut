# CLAUDE.md — zima-nut

General rules for every project live in `~/CLAUDE.md`. This file holds only what is specific to this one.

## What it is

Three scripts that plug into the NUT that **ZimaOS** already runs on the owner's **ZimaBoard**, for the **Hikvision DS-UPS2000**:

- shut the Zima down at `CHARGE_LOW` % on battery;
- send the UPS `shutdown.return` right before, so it cuts its outlets and powers them again when mains returns;
- the board then boots by itself.

The install, the tests and the upkeep are `README.md`. What changed and when is `CHANGELOG.md`.

## Current state (2026-12-06)

- Installed on the Zima in `/DATA/AppData/zima-nut`, `DRY_RUN=0`, `CHARGE_LOW=30`. `./install.sh --check` is all ok.
- The Zima: `user@<zima-address>` (Tailscale address, user `user`). Root: `sudo -i`, same password.
- Verified on the hardware:
  - the FSD, the `shutdown.return` and the outlets going off about 2 min later;
  - the router and the Zima booting by themselves when mains came back.
- Not verified yet:
  - a real discharge down to 30 %;
  - whether the UPS honours `ups.delay.start`: it powered the outlets ~25 s after mains came back, not 180 s.

## Facts already settled (do not re-research)

- **The UPS.** USB `0665:5161` (Cypress USB-to-serial bridge), Megatec/Q1 protocol, firmware V3.65. It is NOT the Richcomm `0925:1234` that version 0.1.0 assumed.
- **ZimaOS NUT.** ZimaOS 1.8.0 ships NUT 2.8.4 and has already set it up for this UPS:
  - `nut-driver@ups` runs `nutdrv_qx`;
  - `nut-server` runs upsd with `LISTEN 0.0.0.0 3493`;
  - `nut-monitor` runs upsmon as master; its NOTIFYCMD is upssched.
- **Why ZimaOS's own protection is not enough.**
  - `/etc` is an overlay (upper layer `/mnt/overlay/upper_etc`); the UPS config lives only in that layer.
  - The `nutshutdown` hook in `/usr/lib/systemd/system-shutdown` runs after the overlay is unmounted. It sees the lower `/etc` (usbhid-ups, no killpower flag) and never sends killpower.
  - Hence `poweroff.sh` sends `shutdown.return` itself, before `poweroff`.
- **No container.** A container cannot claim the USB device while the host's driver holds it. The Docker design of 0.1.0 is gone; do not bring it back.
- **The web UI.** Its UPS switch shows Off and its dialog says "No available options" for this unit. Leave it alone: confirming that dialog may rewrite the working config.
- **Noise.** `enphase-monitor@ups` fails in a loop in the journal. It is harmless and not ours.
- **Megatec delays.** `offdelay` is 12..600 s and whole minutes above 60; `ondelay` is whole minutes. `poweroff.sh` sets both at runtime with `upsrw`.
- **ZimaOS filesystem.** Buildroot, read-only root, no package manager. Persistent data lives under `/DATA`. `/DATA` is `user`'s home and is owned by root, so `scp` to `~` fails; `ship.sh` copies to `/tmp`.

## Driving the Zima from this Mac

- **Never ask for a password in chat**, and never put one in a command (`sshpass`, `sudo -S`, `echo … |`).
- **Avoid sshd's penalties.** OpenSSH 10.2 penalises a source that opens connections without logging in or aborts a login. You then get "Not allowed at this time" or "Connection reset". Do not probe port 22 with `nc` or `ssh -o BatchMode`; after a penalty, wait 1–2 min.
- **Use tmux.** The Bash tool has no TTY, so password SSH and `sudo` cannot run directly.
  1. Ask the owner to open a separate Terminal window and run:
     - `tmux new -s zima`
     - `ssh user@<zima-address>` (password)
     - `sudo -i` (password)
     - `cd /DATA/AppData/zima-nut`
  2. Send short commands with `tmux send-keys -t zima '<command>' Enter`.
  3. Send longer ones, or ones with quotes, from a scratchpad file: `tmux load-buffer FILE && tmux paste-buffer -t zima`. Files go over the same way, as a base64 heredoc.
  4. Read the result with `tmux capture-pane -t zima -p -S -200`. The pane may lag a few seconds.
- **Physical actions belong to the owner:** the UPS plug, external disks, watching the router. Before any test that cuts the UPS outlets, the external disks must be unplugged: mains loss killed the owner's old HDD.

## Layout

- `install.sh`, run as root on the Zima:
  - backs up the three `/etc` files into `backup/` (first run only);
  - creates `settings.env` and `upsd.pw`;
  - adds the upsd user `zimanut` (`actions = SET`, `instcmds = shutdown.return`);
  - points `SHUTDOWNCMD` at `poweroff.sh`;
  - rewrites `/etc/upssched.conf` without ZimaOS's 5-minute timer;
  - restarts `nut-server` and `nut-monitor`.

  `--check` verifies all of it and exits 1 on a failure. `--uninstall` restores `backup/`.
- `upssched-cmd.sh`, the CMDSCRIPT:
  - ONBATT starts a detached watcher (one at a time, `flock`);
  - the watcher polls `battery.charge` every 20 s while the status has `OB`;
  - at `CHARGE_LOW` it runs `upsmon -c fsd`, or with `DRY_RUN=1` only logs.

  LB still makes upsmon shut down earlier.
- `poweroff.sh`, the SHUTDOWNCMD:
  - sets `ups.delay.shutdown` and `ups.delay.start` and reads them back;
  - sends `shutdown.return`, then `exec poweroff` whatever happened;
  - `--check` only sets and reads the delays.
- `ship.sh`, on the Mac: packs the four files and copies the archive to `/tmp/zima-nut.tar.gz` on the Zima.
- Everything logs with tag `zima-nut`: `journalctl -t zima-nut`.

## Traps

- `settings.env` and `upsd.pw` live only on the Zima. They are never shipped and are in `.gitignore`. Re-running `install.sh` keeps both.
- `settings.env` is sourced by shell: `KEY=value`, no spaces around `=`.
- In a test with `CHARGE_LOW=100` and `DRY_RUN=0` any mains loss shuts the Zima down at once. Always put `CHARGE_LOW=30` back and run `--check` (README step 5).
- A ZimaOS update, or saving the UPS settings in the web UI, may rewrite `/etc/upsmon.conf` or `/etc/upssched.conf`. `./install.sh --check` shows it; `./install.sh` fixes it.
- Not changed, the owner knows:
  - ZimaOS's `monuser` has the same default password on every install;
  - upsd listens on `0.0.0.0`, so a host on the LAN or tailnet could trigger an FSD.

## Release

There is no CI and no deploy pipeline: the Zima runs whatever was last shipped and installed there. Record each change in `CHANGELOG.md` (`## x.y.z — YYYY-MM-DD`).
