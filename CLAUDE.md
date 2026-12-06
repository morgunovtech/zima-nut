# CLAUDE.md — zima-nut

General rules for every project live in `~/CLAUDE.md`. This file holds only what is specific to this one.

## What it is

NUT in a Docker container on the owner's **ZimaBoard** (ZimaOS). The container shuts the board down cleanly when the **Hikvision DS-UPS2000** loses mains. The procedure, with the expected output of every step, is `README.md`, «Установка». Follow it step by step and check each result before going on.

## Current state (2026-12-06)

- The repo was created by a cloud session. Everything was built and simulated there; nothing has run on the Zima yet. Start at README step 2.
- The owner has done README step 1 in the browser: UPS feature off, SSH on.
- The Zima: `user@<zima-address>` (Tailscale address, user `user`). Root: `sudo -i` with the same password. That is per community guides, not yet seen on this box.

## Facts already settled (do not re-research)

- The DS-UPS2000 has a USB port with a Richcomm USB-to-serial bridge, ID `0925:1234`, usually product `UPS USB Mon V2.0`.
- ZimaOS's own UPS support runs only `usbhid-ups`. This UPS is not HID, so the built-in feature must stay **off**: two programs cannot hold one USB device.
- Working recipe for a Hikvision 2000VA: `nutdrv_qx`, `subdriver=armac`, `vendorid=0925`, `productid=1234`, Megatec protocol (networkupstools/nut#3132). `armac` exists since NUT 2.8.0. The image uses NUT 2.8.1 from Ubuntu 24.04.
- Other bridge revisions share the same ID:
  - `UPS USB MON V1.4` needs `subdriver=richcomm-svc` (nut#3565). It is merged to `master` 2026-08-17 and not in any release; the latest release is 2.8.5.
  - Units with an 0xA3/0xAF-framed variant are supported by nothing yet (comment in nut#3132).
  - If `probe.sh` finds nothing, the next task is a Dockerfile that builds NUT from a pinned `master` commit.
- ZimaOS is Buildroot-based:
  - the root filesystem is read-only, there is no package manager, persistent data lives under `/DATA`; this project uses `/DATA/AppData/zima-nut`;
  - whether `docker compose` exists is unknown, so everything uses plain `docker run` (`start.sh`).

## Driving the Zima from this Mac

- **Never ask for a password in chat**, and never put one in a command (`sshpass`, `sudo -S`, `echo … |`).
- The Bash tool has no TTY, so password SSH and `sudo` cannot run directly. Use tmux:
  1. Check `command -v tmux`. If it is missing, suggest `brew install tmux`.
  2. Ask the owner to open a separate Terminal window and run:
     - `tmux new -s zima`
     - `ssh user@<zima-address>` (password)
     - `sudo -i` (password)
     - `cd /DATA/AppData/zima-nut`

     The window stays open.
  3. Send each command with `tmux send-keys -t zima '<command>' Enter`.
  4. Read the result with `tmux capture-pane -t zima -p -S -200`. Poll long steps (`docker build`, `probe.sh`) every 15–30 s.
- `./ship.sh` (README step 2) asks for the password, so the owner runs it, or it runs inside the tmux window before `ssh`.
- Physical actions belong to the owner: pulling or returning the UPS plug, unplugging external disks, watching the UPS, BIOS. Tell them what to do and when.
- Do not go past README step 8 unless the log shows `host poweroff command is reachable through nsenter`.
- Before README step 9 and step 11, the external disks must be unplugged. Mains loss is what killed the owner's old external HDD.

## Layout

- `Dockerfile`: Ubuntu 24.04 with `nut-server`, `nut-client`, `usbutils`, `libusb-1.0-0-dev`. The last one only provides the `libusb-1.0.so` symlink that `nut-scanner` dlopen()s; without it USB scanning is silently off.
- `entrypoint.sh`:
  - renders `ups.conf`, `upsd.conf`, `upsd.users`, `upsmon.conf` and `upssched.conf` from the environment;
  - runs the driver, `upsd` and `upsmon -p`, all in the foreground; if any of them exits, the container exits and Docker restarts it;
  - links `/run/nut/console` to its own stdout, so script lines reach `docker logs` even from upssched's detached timer.
- `upssched-cmd.sh`: ONBATT starts the timer `ONBATT_SHUTDOWN_AFTER`, ONLINE cancels it; when it fires, it runs `upsmon -c fsd`. LB is the backstop.
- `host-poweroff.sh` is `SHUTDOWNCMD`:
  - with `DRY_RUN=1` it only logs and checks that `nsenter` reaches the host;
  - otherwise it sends `upscmd shutdown.return` (when `UPS_RETURN=1`), then runs `nsenter -t 1 -m -u -i -n -p -- sh -c 'systemctl poweroff || poweroff'`.
- `probe.sh`: tries `armac`, then `armac` with `megatec`; with `all`, every subdriver of the build. It uses `nutdrv_qx -d 1` and its own `NUT_CONFPATH`. Run it only while the `zima-nut` container is stopped or absent.
- `start.sh`: recreates the container (`--privileged --pid host -p 3493:3493 -v /dev/bus/usb:/dev/bus/usb --env-file settings.env --restart unless-stopped`). It creates `settings.env` from `settings.example.env` only if it is missing.
- `ship.sh`: runs on the Mac. It packs everything except `settings.env` and copies it to `user@<zima-address>:~/zima-nut.tar.gz`.

## Traps

- `settings.env` lives only on the Zima and is never shipped. If an update overwrote it, `DRY_RUN=1` would come back silently and the protection would be off. Keep it out of `ship.sh`; it is in `.gitignore`.
- `docker --env-file` takes values literally: no quotes, no spaces around `=`. An empty value (`UPS_PROTOCOL=`) leaves the line out of `ups.conf`.
- `upsd` must not list both `0.0.0.0` and `127.0.0.1`: the second `LISTEN` fails. Local clients use `127.0.0.1`, never `localhost`, because `localhost` may resolve to `::1`.
- Megatec/Q1 delays:
  - `offdelay` is 12..600 s and whole minutes above 60;
  - `ondelay` is whole minutes;
  - `UPS_OFFDELAY` (120) must cover the Zima's own shutdown time, which is still to be measured in README step 11.
- In `DRY_RUN=1` with mains out, `upsmon` exits after the dry shutdown and the container restarts. That repeats every 40–50 s and is expected.
- The cloud sandbox could not test `nsenter` into PID 1: `/proc/1/ns` is closed there even for root. README step 8 is the first real test of it.

## Not verified yet (verified only on the Zima)

- `armac` answering this unit.
- `nsenter` reaching ZimaOS's PID 1.
- The UPS firmware honouring `shutdown.return`.
- ZimaOS shutting down within 120 s.
- `sudo -i` for `user`.
- The BIOS option names on ZimaBoard.

## Release

There is no CI and no deploy pipeline: the Zima runs whatever was last shipped and built there. Record each change in `CHANGELOG.md` (`## x.y.z — YYYY-MM-DD`).
