#!/bin/sh
# upsmon's SHUTDOWNCMD (install.sh points /etc/upsmon.conf here).
# Before powering the Zima off it tells the UPS to cut its outlets in UPS_OFFDELAY seconds and
# power them again UPS_ONDELAY seconds after mains is back, so the Zima boots by itself then.
# If mains returns within those UPS_OFFDELAY seconds, this UPS still cuts the outlets and keeps
# them off: keep UPS_OFFDELAY short, just above the Zima's shutdown time.
# ZimaOS's own nutshutdown hook cannot do it: it runs after the /etc overlay that holds the
# UPS config is unmounted, finds no killpower flag and skips the UPS.
#   poweroff.sh --check   sets the delays and reads them back; sends nothing, powers nothing off.
DIR=/DATA/AppData/zima-nut
UPS=ups@127.0.0.1
# A missing settings.env must not stop the power-off: sh exits on a "." it cannot read.
# shellcheck source=settings.example.env
[ ! -r "$DIR/settings.env" ] || . "$DIR/settings.env"
: "${UPS_OFFDELAY:=60}" "${UPS_ONDELAY:=180}" # defaults, should settings.env lack them
PW="$(cat "$DIR/upsd.pw")"
log() { logger -t zima-nut "$*"; echo "zima-nut: $*"; }
last_line() { l="$(printf '%s\n' "$1" | tail -n 1)"; echo "${l:-no answer}"; }

set_delays() {
  upsrw -s ups.delay.shutdown="$UPS_OFFDELAY" -u zimanut -p "$PW" -w "$UPS" >/dev/null 2>&1 || return 1
  upsrw -s ups.delay.start="$UPS_ONDELAY" -u zimanut -p "$PW" -w "$UPS" >/dev/null 2>&1 || return 1
  [ "$(upsc "$UPS" ups.delay.shutdown 2>/dev/null)" = "$UPS_OFFDELAY" ] &&
    [ "$(upsc "$UPS" ups.delay.start 2>/dev/null)" = "$UPS_ONDELAY" ]
}

if [ "${1:-}" = --check ]; then
  if set_delays; then
    log "check OK: UPS login works, outlets off ${UPS_OFFDELAY}s after shutdown, on ${UPS_ONDELAY}s after mains returns"
    exit 0
  fi
  log "check FAILED: could not set ups.delay.shutdown/ups.delay.start as user zimanut"
  exit 1
fi

# shutdown.return goes out only while the UPS confirms it is on battery. This UPS (Megatec,
# firmware V3.65) cuts its outlets even when mains returns before UPS_OFFDELAY runs out, and then
# keeps them off until someone presses its button.
#   OL: mains came back while upsmon was deciding: reboot, no UPS command.
#   unknown: upsd cannot read the UPS, so a command would not get through either: power off and
#     leave the UPS alone (the Zima then stays off until its power is cycled).
status() {
  for _ in 1 2 3; do
    st="$(upsc "$UPS" ups.status 2>/dev/null)" && [ -n "$st" ] && { echo "$st"; return; }
    sleep 2
  done
}
on_battery_or_leave() {
  st="$(status)"
  case " $st " in
    *" OB "*) return 0 ;;
    *" OL "*) log "mains is back (status $st): rebooting instead of powering off, no UPS command"
      exec /usr/sbin/reboot ;;
    *) log "cannot read the UPS status: powering off without a UPS command, the Zima will NOT boot by itself"
      exec /usr/sbin/poweroff ;;
  esac
}
on_battery_or_leave

# Power off whatever happens below: a failed UPS command must not keep the Zima running on battery.
if set_delays; then
  when="in ${UPS_OFFDELAY}s and power them again ${UPS_ONDELAY}s after mains returns"
else
  log "could not set the UPS delays: sending shutdown.return with the driver's own delays"
  when="after the driver's own delay and power them again when mains returns"
fi
on_battery_or_leave # mains may have come back while the delays were set
# upscmd exits 0 even when the driver reports the command as failed: with -w only its text says so
# ("SUCCESS" or "ERR ..."). An error there is "not confirmed", not "refused": on 2026-12-25 the driver
# said "ERR FAILED" and the Zima was up again 5 minutes later. The command is not sent twice: what a
# repeat does to a countdown already running on this UPS is not known.
if answer="$(upscmd -u zimanut -p "$PW" -w "$UPS" shutdown.return 2>&1)"; then
  case "$answer" in
    *SUCCESS*) log "UPS will cut its outlets $when" ;;
    *) log "UPS did not confirm shutdown.return ($(last_line "$answer")). If it took the command, it will cut its outlets $when; if not, the Zima will NOT boot by itself" ;;
  esac
else
  log "shutdown.return failed ($(last_line "$answer")): the Zima will probably NOT boot by itself when mains returns"
fi
exec /usr/sbin/poweroff
