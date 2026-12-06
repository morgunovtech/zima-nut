#!/bin/sh
# upsmon's SHUTDOWNCMD (install.sh points /etc/upsmon.conf here).
# Before powering the Zima off it tells the UPS to cut its outlets in UPS_OFFDELAY seconds and
# power them again UPS_ONDELAY seconds after mains is back, so the Zima boots by itself then.
# ZimaOS's own nutshutdown hook cannot do it: it runs after the /etc overlay that holds the
# UPS config is unmounted, finds no killpower flag and skips the UPS.
#   poweroff.sh --check   sets the delays and reads them back; sends nothing, powers nothing off.
DIR=/DATA/AppData/zima-nut
UPS=ups@127.0.0.1
# shellcheck source=settings.example.env
. "$DIR/settings.env"
: "${UPS_OFFDELAY:=120}" "${UPS_ONDELAY:=180}" # defaults, should settings.env lack them
PW="$(cat "$DIR/upsd.pw")"
log() { logger -t zima-nut "$*"; echo "zima-nut: $*"; }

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

# Power off whatever happens below: a failed UPS command must not keep the Zima running on battery.
if set_delays; then
  when="in ${UPS_OFFDELAY}s and power them again ${UPS_ONDELAY}s after mains returns"
else
  log "could not set the UPS delays: sending shutdown.return with the driver's own delays"
  when="after the driver's own delay and power them again when mains returns"
fi
if upscmd -u zimanut -p "$PW" -w "$UPS" shutdown.return >/dev/null 2>&1; then
  log "UPS will cut its outlets $when"
else
  log "UPS refused shutdown.return: the Zima will NOT boot by itself when mains returns"
fi
exec /usr/sbin/poweroff
