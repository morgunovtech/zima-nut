# CLAUDE.md — zima-nut

General rules for every project live in `~/CLAUDE.md`. This file holds only what is specific to this one.

## What it is

Three scripts that plug into the NUT that **ZimaOS** already runs on the owner's **ZimaBoard**, for the **Hikvision DS-UPS2000**:

- shut the Zima down at `CHARGE_LOW` % on battery;
- send the UPS `shutdown.return` right before, so it cuts its outlets and powers them again when mains returns;
- the board then boots by itself.

The install, the tests and the upkeep are `README.md` (English, the public one) and its Russian twin `README.ru.md`: change both together. What changed and when is `CHANGELOG.md`. The repo is public (MIT); it is listed in `~/PROJECTS.md` and `~/CLAUDE.md` but deliberately not in `projects.json` (the owner's decision of 2026-12-06: too small for the showcase).

## Current state (2026-12-07)

- ZimaOS 1.8.1: the update from 1.8.0 kept the setup (`--check` all ok right after the boot), and `zima-nut-check.service` repaired a `SHUTDOWNCMD` broken on purpose.
- Installed on the Zima as the zpkg module `zima-nut` 0.3.0 (scripts in `/DATA/AppData/zima-nut`), `DRY_RUN=0`, `CHARGE_LOW=30`, `UPS_OFFDELAY=60`. `./install.sh --check` is all ok.
- 0.3.1 (2026-12-19: `poweroff.sh` powers off without `settings.env`) is tagged and released; that it reached the Zima is not recorded here. `cat /DATA/AppData/zima-nut/VERSION` on the Zima says which version runs.
- The self-check timer reports to a healthchecks.io check of the owner's (`HC_PING_URL` in `settings.env` on the Zima only).
- The Zima's address and user: `~/ClaudeContext/zima-nut.md` (outside git: the repo is public).
- Verified on the hardware:
  - the FSD, the `shutdown.return` and the outlets going off about 2 min later;
  - the router and the Zima booting by themselves when mains came back;
  - 0.3.0 on 2026-12-07: `zpkg install` over a hand install (zpkg starts `zima-nut.service`, which deploys), `--heal` taking a new module version, a reboot (module merged, `--check` all ok), `--uninstall` + `zpkg remove` giving back the ZimaOS files, `zpkg install` again after that.
  - a real outage on 2026-12-25: the shutdown by `ONBATT_MAX_MIN` at 58 %, the Zima booting 5 min later. The driver answered `shutdown.return` with `ERR FAILED`; whether the outlets were cut by the command is inferred from the boot, nobody watched them.
- Not verified yet:
  - a real discharge down to 30 %;
  - the reboot in `poweroff.sh` when mains is back by the time the shutdown starts.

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
- **The charge reads 77 % seconds after mains is lost on a full battery**, 100 % on mains (2026-12-26). The outage of 2026-12-25 took 77 → 58 % in 20 min at 11 % load. Compare charges under load only.
- **USB pulled and put back** (2026-12-26): `COMMBAD` after about 9 s; the driver reconnects by itself in 4 s, `COMMOK` 5 s later.
- **A disk plugged into the next USB port can hang the UPS** (2026-12-28, twice, the same enclosure declaring 896 mA; a dip of USB power is the likely cause, not proven): it stays on the bus, the data goes stale 8 s later, a driver restart alone fails with `Device not supported`, and de-authorizing the device in sysfs ends in `error -71`. Stopping the driver, `USBDEVFS_RESET` on the device and starting the driver works: `revive` in `upssched-cmd.sh`.
- **No container.** A container cannot claim the USB device while the host's driver holds it. The Docker design of 0.1.0 is gone; do not bring it back.
- **The web UI.** Its UPS switch shows Off and its dialog says "No available options" for this unit. Leave it alone: confirming that dialog may rewrite the working config.
- **Noise.** `enphase-monitor@ups` is for Enphase solar gateways; with this UPS it failed about 2900 times a day. zima-server masks it since 2026-12-28 (`SERVICES_OFF` in its `settings.env`). NUT here does not use it.
- **The UPS keeps its outlets off if mains returns too early.** If mains comes back between `shutdown.return` and the cut, the DS-UPS2000 still cuts the outlets and keeps them off, even after another outage, until its button is pressed. Tested twice on 2026-12-06, with `ups.delay.start` 180 (`S02R0003`) and 0 (`S02`). Hence the reboot in `poweroff.sh` when the status is OL, and `UPS_OFFDELAY` 60: the Zima's shutdown takes ~10–15 s by the journal.
- **`ups.delay.start` counts from the cut**, not from mains returning: after a long outage the outlets come back seconds after mains.
- **Megatec delays.** `offdelay` is 12..600 s and whole minutes above 60; `ondelay` is whole minutes. `poweroff.sh` sets both at runtime with `upsrw`.
- **ZimaOS filesystem.** Buildroot, read-only root, no package manager. Persistent data lives under `/DATA`. `/DATA` is the ZimaOS user's home and is owned by root, so `scp` to `~` fails; `ship.sh` copies into `/tmp/zima-nut`, a folder private to the SSH user.

## Driving the Zima from this Mac

- **Never ask for a password in chat**, and never put one in a command (`sshpass`, `sudo -S`, `echo … |`).
- **Avoid sshd's penalties.** OpenSSH 10.2 penalises a source that opens connections without logging in or aborts a login. You then get "Not allowed at this time" or "Connection reset". Do not probe port 22 with `nc` or `ssh -o BatchMode`; after a penalty, wait 1–2 min.
- **SSH is by key only** (passwords are off since 2026-12-06). Anything that does not need root runs straight from the Bash tool: `ssh <user>@<zima-address> '<command>'` (both in `~/ClaudeContext/zima-nut.md`).
- **Root commands go over that SSH by key** when the owner has enabled it (how, and whether it is on: `~/ClaudeContext/zima-nut.md`). `/tmp` on the Zima is a tmpfs: a file copied there is gone after a reboot.
- **Otherwise root goes through tmux**, the Bash tool has no TTY:
  1. Ask the owner to open a separate Terminal window and run:
     - `tmux new -s zima`
     - `ssh <user>@<zima-address>` (no password: the key)
     - `sudo -i` (password)
     - `cd /DATA/AppData/zima-nut`
  2. Before sending `sudo -i` or any command, read the pane and check the prompt is the Zima's: a failed SSH login drops back to the Mac's shell.
  3. Send short commands with `tmux send-keys -t zima '<command>' Enter`.
  4. Send longer ones, or ones with quotes, from a scratchpad file: `tmux load-buffer FILE && tmux paste-buffer -t zima`. Files go over the same way, as a base64 heredoc.
  5. Read the result with `tmux capture-pane -t zima -p -S -200`. The pane may lag a few seconds.
- **Physical actions belong to the owner:** the UPS plug, external disks, watching the router. Before any test that cuts the UPS outlets, the external disks must be unplugged: mains loss killed the owner's old HDD.

## Layout

- `install.sh`, run as root on the Zima:
  - backs up the three `/etc` files into `backup/` (first run only);
  - creates `settings.env` and `upsd.pw`;
  - adds the upsd user `zimanut` (`actions = SET`, `instcmds = shutdown.return`);
  - points `SHUTDOWNCMD` at `poweroff.sh`;
  - rewrites `/etc/upssched.conf` without ZimaOS's 5-minute timer;
  - restarts `nut-server` and `nut-monitor`.

  - keeps the `/etc/ups.conf` that works in `ups.conf.good` and puts it back if the UPS stops answering after that file changed;
  - installs `zima-nut-check.timer` (5 min after boot, daily), which runs `install.sh --heal`.

  `--check` verifies all of it and exits 1 on a failure. `--heal` runs `--check`, installs again if it failed, and pings `HC_PING_URL` (`/fail` on failure): if a ZimaOS update wipes the timer, the pings stop and healthchecks.io alerts. `--uninstall` restores `backup/` and removes the timer.
- `upssched-cmd.sh`, the CMDSCRIPT:
  - ONBATT starts a detached watcher (one at a time, `flock`);
  - the watcher polls `battery.charge` every 20 s while the status has `OB`;
  - at `CHARGE_LOW` %, or after `ONBATT_MAX_MIN` minutes on battery, it runs `upsmon -c fsd`, or with `DRY_RUN=1` only logs. The time limit is there because the charge is the UPS's guess from the voltage.

  LB still makes upsmon shut down earlier.
- `poweroff.sh`, the SHUTDOWNCMD:
  - sets `ups.delay.shutdown` and `ups.delay.start` and reads them back;
  - only on a confirmed `OB` (read at the start and again right before) sends `shutdown.return`, then `exec poweroff` whatever happened; on `OL` reboots with no UPS command, and with the status unreadable powers off with no UPS command;
  - `--check` only sets and reads the delays.
- The ZimaOS module, `zima-nut.raw` (`build.sh`, Linux with squashfs-tools): a systemd-sysext image with the four files and `VERSION` in `/usr/share/zima-nut`, `module/zima-nut.service` and `module/zima-nut.json`. zpkg starts the service, which runs `install.sh --deploy`: copy the files to `/DATA/AppData/zima-nut`, install from there. `/etc` never points into `/usr`, so the setup outlives the module. `--heal` copies a module whose `VERSION` is newer than the one in `/DATA/AppData/zima-nut` (`ship.sh` packs `VERSION` too).
  - zpkg takes the image only as `<name>.raw` with `extension-release.<name>` inside and needs `usr/share/casaos/modules/<name>.json`; a Mod-Store `repo` entry downloads `releases/latest/download/<name>.raw`. Name, asset and Mod-Store entry are all `zima-nut`.
  - Units inside a sysext do not start at boot on ZimaOS: boot is `zima-nut-check.timer` in `/etc`.
- `ship.sh`, on the Mac: `./ship.sh <user>@<zima-address>` packs the four files and copies the archive to `/tmp/zima-nut/zima-nut.tar.gz` on the Zima. The host is an argument so that the public repo carries no default.
- Everything logs with tag `zima-nut`: `journalctl -t zima-nut`.

## Traps

- `settings.env` and `upsd.pw` live only on the Zima. They are never shipped and are in `.gitignore`. Re-running `install.sh` keeps both.
- `settings.env` is sourced by shell: `KEY=value`, no spaces around `=`. `install.sh` appends keys that a newer `settings.example.env` adds; the scripts also default `CHARGE_LOW`, `DRY_RUN` and the delays, so an old file cannot switch the watcher off.
- Every script sources `settings.env` under a `# shellcheck source=settings.example.env` line: CI runs `shellcheck -x`, and a new setting must be in the example.
- In a test with `CHARGE_LOW=100` and `DRY_RUN=0` any mains loss shuts the Zima down at once. Always put `CHARGE_LOW=30` back and run `--check` (README step 5).
- A ZimaOS update, or saving the UPS settings in the web UI, may rewrite `/etc/upsmon.conf` or `/etc/upssched.conf`. `./install.sh --check` shows it; `./install.sh` fixes it.
- Not changed, the owner knows: upsd listens on `0.0.0.0`. A weakness of ZimaOS's upsd setup is reported to IceWhale privately (2026-12-07); the repo is public, so do not describe it in any file here until IceWhale has fixed it.

## Release

CI runs gitleaks and shellcheck. `land` does not know this repo and branch protection needs a public repo, so merge by hand with `gh pr merge --squash` after green CI and the CodeRabbit review, then tag `vX.Y.Z`: the tag must equal the top version of `CHANGELOG.md`, and `module.yml` builds `zima-nut.raw` and attaches it to that release (creating the release if there is none). There is no deploy pipeline: the Zima runs whatever was last shipped and installed there (README steps 1–2), so a merged change is not live until it is installed. Record each change in `CHANGELOG.md` (`## x.y.z — YYYY-MM-DD`).
