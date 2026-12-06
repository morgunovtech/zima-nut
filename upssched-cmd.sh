#!/bin/bash
# upssched's CMDSCRIPT (install.sh points /etc/upssched.conf here).
# On battery it watches battery.charge and asks upsmon for a forced shutdown at CHARGE_LOW %.
# upsmon itself still shuts down on the UPS's low-battery flag (LB), whichever comes first.
set -u
DIR=/DATA/AppData/zima-nut
# shellcheck source=settings.example.env
. "$DIR/settings.env"
: "${CHARGE_LOW:=30}" "${DRY_RUN:=1}" # defaults, should settings.env lack them
UPS=ups@127.0.0.1
log() { logger -t zima-nut "$*"; }

watch_charge() {
  exec 9>/run/zima-nut-watch.lock
  flock -n 9 || exit 0 # one watcher at a time
  while :; do
    # A failed read is not the end of the outage: try again, stop only on a status without OB.
    st="$(upsc "$UPS" ups.status 2>/dev/null)"
    if [ -z "$st" ]; then sleep 20; continue; fi
    case " $st " in
      *" OB "*) ;;
      *) log "not on battery any more: charge watch stopped"; exit 0 ;;
    esac
    charge="$(upsc "$UPS" battery.charge 2>/dev/null)"
    charge="${charge%%.*}"
    if [ -n "$charge" ] && [ "$charge" -le "$CHARGE_LOW" ]; then
      if [ "$DRY_RUN" = 1 ]; then
        log "DRY_RUN=1: battery at ${charge}% (limit ${CHARGE_LOW}%), would ask upsmon for a forced shutdown"
        exit 0
      fi
      log "battery at ${charge}% (limit ${CHARGE_LOW}%): asking upsmon for a forced shutdown"
      /usr/sbin/upsmon -c fsd
      exit 0
    fi
    sleep 20
  done
}

case "${1:-}" in
  onbatt)
    log "mains lost, on battery: shutdown at ${CHARGE_LOW}% charge unless mains returns"
    setsid "$0" watch </dev/null >/dev/null 2>&1 &
    ;;
  watch)   watch_charge ;;
  online)  log "mains is back" ;;
  lowbatt) log "UPS reports low battery: upsmon shuts down now" ;;
  commbad) log "lost contact with the UPS" ;;
  commok)  log "contact with the UPS restored" ;;
  *)       log "event: ${1:-none}" ;;
esac
exit 0
