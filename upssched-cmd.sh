#!/bin/bash
# upssched's CMDSCRIPT (install.sh points /etc/upssched.conf here).
# On battery it watches battery.charge and asks upsmon for a forced shutdown at CHARGE_LOW %,
# or after ONBATT_MAX_MIN minutes on battery, whichever comes first.
# upsmon itself still shuts down on the UPS's low-battery flag (LB), whichever comes first.
set -u
DIR=/DATA/AppData/zima-nut
# shellcheck source=settings.example.env
. "$DIR/settings.env"
: "${CHARGE_LOW:=30}" "${DRY_RUN:=1}" "${ONBATT_MAX_MIN:=20}" # defaults, should settings.env lack them
UPS=ups@127.0.0.1
OUTAGE=/run/zima-nut-onbatt # when the current outage began, in seconds since the epoch
log() { logger -t zima-nut "$*"; }

shut_down() {
  if [ "$DRY_RUN" = 1 ]; then
    log "DRY_RUN=1: $1, would ask upsmon for a forced shutdown"
  else
    log "$1: asking upsmon for a forced shutdown"
    /usr/sbin/upsmon -c fsd && exit 0
    log "upsmon did not take the forced shutdown: trying again in 20 s"
    return
  fi
  exit 0
}

# The charge is the UPS's guess from the battery voltage and may be wrong on an old battery or
# under load; ONBATT_MAX_MIN is the backstop that does not depend on it.
watch_charge() {
  exec 9>/run/zima-nut-watch.lock
  # One watcher at a time. Wait rather than give up: the one holding the lock may have just seen
  # mains back and be about to exit while a new outage begins.
  flock -w 60 9 || exit 0
  local own_start started
  own_start=$(date +%s)
  while :; do
    # A failed read is not the end of the outage: try again, stop only on a status without OB.
    if ! st="$(upsc "$UPS" ups.status 2>/dev/null)" || [ -z "$st" ]; then sleep 20; continue; fi
    case " $st " in
      *" OB "*) ;;
      # ONLINE removes it too, but a restarted upsmon that finds mains back sends no ONLINE.
      *) rm -f "$OUTAGE"; log "not on battery any more: charge watch stopped"; exit 0 ;;
    esac
    charge="$(upsc "$UPS" battery.charge 2>/dev/null)"
    charge="${charge%%.*}"
    # Time counts from the start of this outage (ONBATT writes it, ONLINE removes it), not from
    # when this watcher took the lock: mains may come back and go again between two polls.
    started="$(cat "$OUTAGE" 2>/dev/null)"
    case "$started" in ''|*[!0-9]*) started=$own_start ;; esac
    minutes=$(( ($(date +%s) - started) / 60 ))
    if [ -n "$charge" ] && [ "$charge" -le "$CHARGE_LOW" ]; then
      shut_down "battery at ${charge}% (limit ${CHARGE_LOW}%)"
    elif [ "$ONBATT_MAX_MIN" -gt 0 ] && [ "$minutes" -ge "$ONBATT_MAX_MIN" ]; then
      shut_down "on battery for ${minutes} min (limit ${ONBATT_MAX_MIN} min), battery at ${charge:-?}%"
    fi
    sleep 20
  done
}

case "${1:-}" in
  onbatt)
    # A restarted upsmon (a reinstall, a repair) sends ONBATT again in the same outage: while a
    # watcher still holds the lock, the outage it watches goes on and keeps its start.
    if [ -s "$OUTAGE" ] && ! flock -n /run/zima-nut-watch.lock true; then
      :
    else
      date +%s >"$OUTAGE.tmp" && mv -f "$OUTAGE.tmp" "$OUTAGE" # never seen half-written
    fi
    log "mains lost, on battery: shutdown at ${CHARGE_LOW}% charge or after ${ONBATT_MAX_MIN} min unless mains returns"
    setsid "$0" watch </dev/null >/dev/null 2>&1 &
    ;;
  watch)   watch_charge ;;
  online)  rm -f "$OUTAGE"; log "mains is back" ;;
  lowbatt) log "UPS reports low battery: upsmon shuts down now" ;;
  commbad) log "lost contact with the UPS" ;;
  commok)  log "contact with the UPS restored" ;;
  *)       log "event: ${1:-none}" ;;
esac
exit 0
