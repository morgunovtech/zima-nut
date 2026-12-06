#!/bin/bash
# upsmon's SHUTDOWNCMD. Asks the UPS to cut its output after UPS_OFFDELAY seconds and
# to restore it once mains is back (so the Zima boots again even if power returned
# before the battery ran out), then powers the host off from PID 1's namespaces.
set -u
. /run/nut/zima-nut.env
log() { printf '%s host-poweroff: %s\n' "$(date '+%F %T')" "$*" >>/run/nut/console; }

log "upsmon requested system shutdown"

if [ "$DRY_RUN" = 1 ]; then
  log "DRY_RUN=1: would send shutdown.return to $UPS_NAME (output off in ${UPS_OFFDELAY}s, on ${UPS_ONDELAY}s after mains returns) and power the host off"
  if nsenter -t 1 -m -- /bin/sh -c 'command -v systemctl || command -v poweroff' >/dev/null 2>&1; then
    log "DRY_RUN=1: host poweroff command is reachable through nsenter"
  else
    log "DRY_RUN=1: WARNING host poweroff command NOT reachable (check privileged: true and pid: host)"
  fi
  exit 0
fi

if [ "$UPS_RETURN" = 1 ]; then
  if timeout 15 upscmd -u local -p "$(cat /etc/nut/local.pw)" "$UPS_NAME@127.0.0.1" shutdown.return >/dev/null 2>&1; then
    log "UPS accepted shutdown.return: output off in ${UPS_OFFDELAY}s, back on ${UPS_ONDELAY}s after mains returns"
  else
    log "UPS did not accept shutdown.return; the host goes down anyway"
  fi
fi

log "powering the host off"
nsenter -t 1 -m -u -i -n -p -- /bin/sh -c 'systemctl poweroff || poweroff'
