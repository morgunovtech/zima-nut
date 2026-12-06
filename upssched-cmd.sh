#!/bin/bash
# upssched's CMDSCRIPT: logs UPS events and turns a long stay on battery into FSD.
set -u
. /run/nut/zima-nut.env
log() { printf '%s upssched: %s\n' "$(date '+%F %T')" "$*" >>/run/nut/console; }

case "${1:-}" in
  onbatt-shutdown)
    log "on battery for ${ONBATT_SHUTDOWN_AFTER}s: asking upsmon for a forced shutdown"
    /lib/nut/upsmon -c fsd
    ;;
  onbatt)   log "mains lost, on battery; shutdown in ${ONBATT_SHUTDOWN_AFTER}s unless mains returns" ;;
  online)   log "mains is back; shutdown timer cancelled" ;;
  lowbatt)  log "battery low: upsmon shuts down now" ;;
  fsd)      log "forced shutdown flag set" ;;
  commbad)  log "lost contact with the UPS driver" ;;
  commok)   log "contact with the UPS driver restored" ;;
  nocomm)   log "UPS unreachable for a long time" ;;
  shutdown) log "system shutdown in progress" ;;
  replbatt) log "UPS reports the battery needs replacing" ;;
  *)        log "event: ${1:-none}" ;;
esac
