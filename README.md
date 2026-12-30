# zima-nut

Shuts a **ZimaBoard** down cleanly during a long power cut and starts it again when mains power returns. It adds the step that the UPS support built into **ZimaOS** leaves out: telling the UPS to switch its outlets off and back on.

**License:** [MIT](LICENSE) · **Русская версия:** [README.ru.md](README.ru.md)

zima-nut does not bring its own NUT. ZimaOS already runs NUT for a USB UPS; zima-nut adds three scripts to it in `/DATA/AppData/zima-nut`. It installs as a ZimaOS module with `zpkg`, or by hand.

To see the UPS on the ZimaOS home screen, with its charge, load and time on battery, there is my separate add-on [TidyHome](https://github.com/morgunovtech/tidyhome). Neither needs the other.

**Before you install**

- **Everything on the UPS loses power**, not only the Zima: at the end of a long outage the UPS cuts all its outlets.
- **The automatic start is not guaranteed.** With the tested UPS, mains that returns in the minute between the command and the cut leaves the outlets off until someone presses its button ([details](#how-it-works)). Set up an outside check, such as healthchecks.io, that notices when the Zima stays silent.
- **Tested with:** a **Hikvision DS-UPS2000** (USB `0665:5161`, Megatec protocol, `nutdrv_qx`) on ZimaOS 1.8.0 and 1.8.1 with NUT 2.8.4.
- **Other UPS models:** should work if their driver supports `shutdown.return`. Not tested.

## How it works

- **Short outage.** The UPS carries the load. Nothing shuts down.
- **Long outage.** The Zima shuts down at `CHARGE_LOW` % battery (30 by default) or after `ONBATT_MAX_MIN` minutes on battery (20), whichever comes first. The time limit is the backstop for a wrong charge reading: the UPS guesses the charge from the battery voltage. It also shuts down at once if the UPS raises its own low-battery flag (LB).
- **Right before power-off.** The Zima sends the UPS `shutdown.return`. `UPS_OFFDELAY` seconds later (60) the UPS cuts all its outlets, so the battery is not drained to zero.
- **Mains came back just before that.** If mains is already back when the shutdown starts, the Zima reboots instead and sends the UPS nothing.
- **Mains is back.** The UPS powers its outlets again and everything on them boots. It never powers them from the battery, so the Zima does not boot into a half-empty battery.
- **Self-check.** A systemd timer runs 5 minutes after boot and once a day. It checks the setup, repairs it if a ZimaOS update has rewritten it, and reports to [healthchecks.io](https://healthchecks.io).
- **The UPS itself.** If the UPS does not answer for 2 minutes (its USB cable, its driver), healthchecks.io alerts once, and tells you when it is back. A restart of NUT or the first 5 minutes after a boot are not news. If the UPS is still on the USB bus but silent, the Zima first tries to bring it back itself: it resets that one USB device and restarts the driver, twice before the alert and then every 15 minutes. That needs `python3`, which ZimaOS has, and `vendorid` and `productid` in `/etc/ups.conf`.
- **The battery.** Every outage of a minute or more is written down: how long, the charge at both ends, the load. When the battery runs down twice as fast as in an earlier outage, or one and a half times as fast twice in a row, healthchecks.io alerts once, and `install.sh --check` says so until a healthy outage or `upssched-cmd.sh new-battery`. Only comparable outages count: 12 hours on mains before (and since the last boot), 10 minutes long or down to 50 %, a load no higher than before (within a tenth). So the first long outage is only the measure.

**Tested on the hardware on 2026-12-06:**

- the forced shutdown;
- the outlets cut `UPS_OFFDELAY` seconds later;
- the automatic boot when mains returned. The UPS counts `UPS_ONDELAY` from the moment it cut the outlets, so after a long outage they come back within seconds of mains;
- a ZimaOS update from 1.8.0 to 1.8.1 kept the setup, and the self-check put back a `SHUTDOWNCMD` changed by hand;
- on 2026-12-07, the module: `zpkg install`, a reboot, then `install.sh --uninstall` and `zpkg remove` giving back the ZimaOS files.

**A real outage on 2026-12-25:** 20 minutes on battery (58 % left), a clean shutdown by the time limit, and the Zima was up again 5 minutes after the shutdown began. The driver reported `shutdown.return` as failed (`ERR FAILED`) that time, so the log of 0.3.2 and later calls such a command "not confirmed" instead of promising the cut.

**The UPS watch, 2026-12-26.** With the USB cable pulled, `upsd` called the data stale after 8 s; with the cable back, the driver reconnected by itself in 4 s. On a full battery the charge read 100 % on mains and 77 % within seconds of the plug being pulled: it is a guess from the voltage. That is why the first charge of an outage is taken 20 s into it.

**Put the router on the UPS too.** Without it the home has no internet from the first second of an outage, and no alert can leave the Zima until mains and the internet are back.

**Known limit of this UPS.** If mains returns in the `UPS_OFFDELAY` seconds between the command and the cut, the DS-UPS2000 (firmware V3.65) still cuts its outlets and then keeps them off, even after another outage, until someone presses its power button. Tested twice, with `ups.delay.start` 180 and 0. That is why `UPS_OFFDELAY` is short: the Zima's shutdown takes about 15 s, so 60 s is a safe margin and a short window. If it ever happens, healthchecks.io alerts when the daily report does not come.

**Not tested yet:**

- a real discharge down to 30 %;
- the reboot when mains is back by the time the shutdown starts;
- the alerts of the UPS watch on the hardware: the script was run against a stand-in for NUT;
- the warning about an ageing battery on a battery that has really aged.

## Why ZimaOS alone is not enough

- **What ZimaOS does.** It sets up NUT for the UPS and shuts the board down after 5 minutes on battery.
- **What it misses.** It never makes the UPS cycle its outlets. They stay powered, so after the outage the board stays off until someone replugs its power supply.
- **The cause.**
  - ZimaOS keeps its UPS config in an overlay on top of `/etc`.
  - NUT's final `nutshutdown` hook runs after that overlay is unmounted.
  - The hook sees the stock `/etc`, finds no `/etc/killpower` flag and skips the UPS.

  The same bug with another UPS: [IceWhaleTech/ZimaOS#667](https://github.com/IceWhaleTech/ZimaOS/issues/667).
- **The fix here.** zima-nut sends `shutdown.return` from upsmon's `SHUTDOWNCMD`, while upsd is still running.
- **The web UI.** For this UPS its switch (Settings → General → Power loss protection) shows "No available options", although NUT drives the UPS fine. **Leave that switch alone:** confirming that dialog may rewrite the working config.

## What `install.sh` changes

| ZimaOS file | Change |
|---|---|
| `/etc/upsd.users` | Adds user `zimanut`, allowed to set the UPS delays and send `shutdown.return`. Its password is random, kept in `upsd.pw`, never in git. |
| `/etc/upsmon.conf` | Points `SHUTDOWNCMD` to `poweroff.sh`: set the delays, send `shutdown.return`, then `poweroff`. Makes sure `NOTIFYCMD` is upssched and `NOTIFYFLAG ONBATT`/`ONLINE`/`COMMBAD`/`COMMOK` include `EXEC`, so the charge watcher and the UPS watch start. |
| `/etc/upssched.conf` | Points `CMDSCRIPT` to `upssched-cmd.sh`, which watches the charge on battery. ZimaOS's 5-minute timer is gone. |
| `/etc/ups.conf` | Nothing. The config that works is kept in `ups.conf.good`; if the UPS stops answering after this file changed, the self-check puts the working one back and keeps the replaced one in `ups.conf.replaced`. |
| `/etc/systemd/system/zima-nut-check.{service,timer}` | Adds the self-check: `install.sh --heal` 5 min after boot and daily. |

The first run saves the original files to `/DATA/AppData/zima-nut/backup/`.

## Install

> [!WARNING]
> Before any test that pulls the UPS plug, unplug external disks. A power cut is what killed the owner's previous external HDD.

1. **Install.** Either way, the scripts end up in `/DATA/AppData/zima-nut` and run from there.

   **As a ZimaOS module** (`zpkg`). On the Zima (`ssh user@zima-address`):

   ```sh
   sudo -i
   d=$(mktemp -d) && cd "$d" &&
     curl -fLO https://github.com/morgunovtech/zima-nut/releases/latest/download/zima-nut.raw &&
     curl -fLO https://github.com/morgunovtech/zima-nut/releases/latest/download/zima-nut.raw.sha256 &&
     sha256sum -c zima-nut.raw.sha256 && zpkg install "$d/zima-nut.raw"
   ```

   - The file must be called `zima-nut.raw`: zpkg refuses an image under any other name.
   - zpkg starts `zima-nut.service`. It copies the scripts from the module to `/DATA/AppData/zima-nut` and runs `install.sh` there.
   - After a reboot the self-check timer keeps the setup in place. The module's service does not need to run again.
   - The image is checked against its `.sha256` before zpkg gets it, in a folder only root can write to.
   - A new version: the same lines with `zpkg remove zima-nut &&` before `zpkg install`. `settings.env` and the password stay.

   **By hand, without zpkg.** On the Mac, in this repo:

   ```sh
   ./ship.sh user@zima-address
   ```

   It ends with `copied to user@zima-address:/tmp/zima-nut/zima-nut.tar.gz`. Then on the Zima:

   ```sh
   sudo -i
   d=$(mktemp -d) && tar xzf /tmp/zima-nut/zima-nut.tar.gz -C "$d" && "$d/install.sh" --deploy
   ```

   `--deploy` copies the scripts to `/DATA/AppData/zima-nut` while holding the self-check's lock, then installs from there.

2. **Check.**

   ```sh
   cd /DATA/AppData/zima-nut
   ./install.sh --check
   ```

   Every line says `ok`, apart from `note` lines. The last one says `note DRY_RUN=1: at 30% or after 20 min it only logs`: a first install never shuts the Zima down by itself until you set `DRY_RUN=0`.

3. **Dry run.** The charge watcher only logs here. Make sure `DRY_RUN=1` (a reinstall keeps the old `settings.env`) and set the threshold to 100 % so it fires at once:

   ```sh
   sed -i 's/^DRY_RUN=.*/DRY_RUN=1/' settings.env
   sed -i 's/^CHARGE_LOW=.*/CHARGE_LOW=100/' settings.env
   journalctl -f -t zima-nut
   ```

   - Pull the UPS plug. Within seconds the log says `DRY_RUN=1: battery at …% (limit 100%), would ask upsmon for a forced shutdown`.
   - Put the plug back. The log says `mains is back`.

   `DRY_RUN` stops only the charge watcher: if the UPS raises LB, upsmon still shuts the Zima down.

4. **Full test.**

   ```sh
   sed -i 's/^DRY_RUN=.*/DRY_RUN=0/' settings.env
   ```

   - Pull the plug. The Zima shuts down at once.
   - `UPS_OFFDELAY` seconds later (60 by default) the UPS cuts its outlets.
   - Put the plug back. The Zima boots by itself.

5. **Production.** This step is required: without it, any power cut shuts the Zima down at once.

   ```sh
   cd /DATA/AppData/zima-nut
   sed -i 's/^CHARGE_LOW=.*/CHARGE_LOW=30/' settings.env
   ./install.sh --check
   ```

   Every line says `ok`. The last one says `DRY_RUN=0: shuts down at 30% or after 20 min on battery`.

6. **Outside alert.**
   - On [healthchecks.io](https://healthchecks.io), create a check with a period of 1 day and a grace time of 2 hours.
   - Put its ping URL into `settings.env` as `HC_PING_URL=https://hc-ping.com/…`.
   - Run:

     ```sh
     /DATA/AppData/zima-nut/install.sh --heal
     ```

   The check on healthchecks.io turns green. From now on it alerts in two cases:
   - the self-check fails;
   - the self-check stops reporting, because a ZimaOS update removed the timer or the Zima has been off for a long time.

## Upkeep

```sh
sudo -i
/DATA/AppData/zima-nut/install.sh --check
```

- With `HC_PING_URL` set, the timer runs this check daily and repairs what it can.
- If you run it by hand and see `FAIL` lines, run `/DATA/AppData/zima-nut/install.sh` again. `settings.env` and the password stay as they are.
- The log: `journalctl -t zima-nut`.
- To put everything back as it was: `/DATA/AppData/zima-nut/install.sh --uninstall`, then, if it came as a module, `zpkg remove zima-nut`. Removing the module alone changes nothing on the Zima: the scripts run from `/DATA/AppData/zima-nut` and keep working.

## Settings (`settings.env`)

| Key | Default | Meaning |
|---|---|---|
| `CHARGE_LOW` | 30 | Battery % at which the Zima shuts down. The UPS estimates the charge from battery voltage, which is rough under load. |
| `ONBATT_MAX_MIN` | 20 | Minutes on battery after which the Zima shuts down whatever the charge. 0 turns it off. |
| `UPS_OFFDELAY` | 60 | Seconds from the command to the outlets going off. Must cover the Zima's shutdown (about 15 s); keep it short, see the known limit above. Megatec limits: 12..600, whole minutes above 60. |
| `UPS_ONDELAY` | 180 | Seconds from the cut to the outlets going on, once mains is back; whole minutes. |
| `DRY_RUN` | 1 | 1: at the threshold, only log. 0: shut down. |
| `HC_PING_URL` | empty | healthchecks.io ping URL for the self-check. Empty means no outside alert. |
| `WATCH_ALERT` | 1 | 1: alert to `HC_PING_URL` when the UPS stops answering and when the battery has aged. 0: only log it and keep it in `/run/zima-nut-gone`, for when something else tells you. |

## Security

upsd in ZimaOS listens on all addresses, port 3493, and zima-nut does not change that. Keep port 3493 inside your home network: do not forward it from the router.

## What this creates outside the repo

| What | Where | How to remove |
|---|---|---|
| Scripts, `settings.env`, `upsd.pw`, `ups.conf.good`, `backup/`, `battery-runs`, `VERSION` (and `ups.conf.replaced` if the self-check ever replaced `/etc/ups.conf`) | The Zima, `/DATA/AppData/zima-nut` | First `install.sh --uninstall`, then `rm -rf /DATA/AppData/zima-nut`. |
| The module `zima-nut` (scripts in `/usr/share/zima-nut`, `zima-nut.service`), if installed with zpkg | The Zima, merged into `/usr` | After `install.sh --uninstall`: `zpkg remove zima-nut`. |
| `zima-nut.raw` | The assets of each GitHub release, built by `.github/workflows/module.yml` | Delete the release asset. |
| User `zimanut`, `SHUTDOWNCMD`, `CMDSCRIPT`, the self-check timer | The Zima, `/etc` | `install.sh --uninstall` |
| The self-check | The owner's healthchecks.io account | Delete the check there. |
| SonarQube Cloud: the project `morgunovtech_zima-nut2` (automatic analysis, no config or token in the repo) and the GitHub App on this repository | sonarcloud.io; the app's installation on GitHub | Delete the project on sonarcloud.io and remove the repository from the app's installation. |
