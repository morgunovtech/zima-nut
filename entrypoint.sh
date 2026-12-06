#!/bin/bash
# Renders the NUT configuration from environment variables, then runs the driver,
# upsd and upsmon in the foreground. When any of the three exits, the container
# exits and Docker restarts it (restart: unless-stopped).
set -euo pipefail

UPS_NAME="${UPS_NAME:-hikvision}"
UPS_DESC="${UPS_DESC:-Hikvision DS-UPS2000}"
UPS_DRIVER="${UPS_DRIVER:-nutdrv_qx}"
UPS_PORT="${UPS_PORT:-auto}"
# The four below may be set to an empty string to leave the line out of ups.conf.
UPS_SUBDRIVER="${UPS_SUBDRIVER-armac}"
UPS_PROTOCOL="${UPS_PROTOCOL-}"
UPS_VENDORID="${UPS_VENDORID-0925}"
UPS_PRODUCTID="${UPS_PRODUCTID-1234}"
# Megatec/Q1: offdelay 12..600 s (whole minutes above 60), ondelay whole minutes.
UPS_OFFDELAY="${UPS_OFFDELAY-120}"
UPS_ONDELAY="${UPS_ONDELAY-180}"
ONBATT_SHUTDOWN_AFTER="${ONBATT_SHUTDOWN_AFTER:-300}"
UPS_RETURN="${UPS_RETURN:-1}"
DRY_RUN="${DRY_RUN:-0}"
NUT_LISTEN="${NUT_LISTEN:-0.0.0.0}"
NUT_PORT="${NUT_PORT:-3493}"
NUT_SECONDARY_USER="${NUT_SECONDARY_USER:-monuser}"
NUT_SECONDARY_PASSWORD="${NUT_SECONDARY_PASSWORD:-}"

CONF=/etc/nut
STATE=/run/nut

mkdir -p "$STATE/upssched"
chmod 0770 "$STATE" "$STATE/upssched"
rm -f "$STATE"/*.pid "$STATE/upssched/upssched.pipe" "$STATE/upssched/upssched.lock" "$STATE/killpower"

# Scripts started by upsmon/upssched write their lines here, so they reach `docker logs`
# even from upssched's detached timer process.
ln -sfn "/proc/$$/fd/1" "$STATE/console"

log() { printf '%s entrypoint: %s\n' "$(date '+%F %T')" "$*"; }

randpw() { tr -dc 'A-Za-z0-9' </dev/urandom | head -c 32 || true; }

# Values the helper scripts need (no secrets in this file).
cat >"$STATE/zima-nut.env" <<EOF
UPS_NAME='$UPS_NAME'
UPS_OFFDELAY='$UPS_OFFDELAY'
UPS_ONDELAY='$UPS_ONDELAY'
UPS_RETURN='$UPS_RETURN'
DRY_RUN='$DRY_RUN'
ONBATT_SHUTDOWN_AFTER='$ONBATT_SHUTDOWN_AFTER'
EOF

LOCAL_PW="$(randpw)"
umask 077
printf '%s' "$LOCAL_PW" >"$CONF/local.pw"

echo "MODE=netserver" >"$CONF/nut.conf"

{
  echo "[$UPS_NAME]"
  echo "  driver = \"$UPS_DRIVER\""
  echo "  port = \"$UPS_PORT\""
  [ -n "$UPS_SUBDRIVER" ] && echo "  subdriver = \"$UPS_SUBDRIVER\""
  [ -n "$UPS_PROTOCOL" ] && echo "  protocol = \"$UPS_PROTOCOL\""
  [ -n "$UPS_VENDORID" ] && echo "  vendorid = \"$UPS_VENDORID\""
  [ -n "$UPS_PRODUCTID" ] && echo "  productid = \"$UPS_PRODUCTID\""
  [ -n "$UPS_OFFDELAY" ] && echo "  offdelay = $UPS_OFFDELAY"
  [ -n "$UPS_ONDELAY" ] && echo "  ondelay = $UPS_ONDELAY"
  echo "  desc = \"$UPS_DESC\""
} >"$CONF/ups.conf"

# 0.0.0.0 already covers 127.0.0.1; listing both makes the second LISTEN fail.
{
  echo "LISTEN $NUT_LISTEN $NUT_PORT"
  if [ "$NUT_LISTEN" != "0.0.0.0" ] && [ "$NUT_LISTEN" != "127.0.0.1" ]; then
    echo "LISTEN 127.0.0.1 $NUT_PORT"
  fi
  echo "MAXAGE 15"
} >"$CONF/upsd.conf"

{
  echo "[local]"
  echo "  password = $LOCAL_PW"
  echo "  upsmon primary"
  echo "  instcmds = ALL"
  echo "  actions = SET FSD"
  if [ -n "$NUT_SECONDARY_PASSWORD" ]; then
    echo "[$NUT_SECONDARY_USER]"
    echo "  password = $NUT_SECONDARY_PASSWORD"
    echo "  upsmon secondary"
  fi
} >"$CONF/upsd.users"

cat >"$CONF/upsmon.conf" <<EOF
MONITOR $UPS_NAME@127.0.0.1 1 local $LOCAL_PW primary
MINSUPPLIES 1
SHUTDOWNCMD "/usr/local/bin/host-poweroff.sh"
NOTIFYCMD /usr/sbin/upssched
POLLFREQ 5
POLLFREQALERT 2
HOSTSYNC 15
DEADTIME 15
POWERDOWNFLAG $STATE/killpower
FINALDELAY 5
NOTIFYFLAG ONLINE SYSLOG+EXEC
NOTIFYFLAG ONBATT SYSLOG+EXEC
NOTIFYFLAG LOWBATT SYSLOG+EXEC
NOTIFYFLAG FSD SYSLOG+EXEC
NOTIFYFLAG COMMOK SYSLOG+EXEC
NOTIFYFLAG COMMBAD SYSLOG+EXEC
NOTIFYFLAG NOCOMM SYSLOG+EXEC
NOTIFYFLAG SHUTDOWN SYSLOG+EXEC
NOTIFYFLAG REPLBATT SYSLOG+EXEC
EOF

cat >"$CONF/upssched.conf" <<EOF
CMDSCRIPT /usr/local/bin/upssched-cmd.sh
PIPEFN $STATE/upssched/upssched.pipe
LOCKFN $STATE/upssched/upssched.lock
AT ONBATT * START-TIMER onbatt-shutdown $ONBATT_SHUTDOWN_AFTER
AT ONLINE * CANCEL-TIMER onbatt-shutdown
AT ONBATT * EXECUTE onbatt
AT ONLINE * EXECUTE online
AT LOWBATT * EXECUTE lowbatt
AT FSD * EXECUTE fsd
AT COMMBAD * EXECUTE commbad
AT COMMOK * EXECUTE commok
AT NOCOMM * EXECUTE nocomm
AT SHUTDOWN * EXECUTE shutdown
AT REPLBATT * EXECUTE replbatt
EOF
umask 022

log "UPS '$UPS_NAME': driver=$UPS_DRIVER subdriver=${UPS_SUBDRIVER:-none} protocol=${UPS_PROTOCOL:-auto} id=${UPS_VENDORID:-any}:${UPS_PRODUCTID:-any}"
log "shutdown after ${ONBATT_SHUTDOWN_AFTER}s on battery or at low battery; UPS output off after ${UPS_OFFDELAY:-default}s, back on ${UPS_ONDELAY:-default}s after mains returns (UPS_RETURN=$UPS_RETURN)"
if [ "$DRY_RUN" = 1 ]; then
  log "DRY_RUN=1: the host will NOT be powered off and the UPS will NOT be commanded. Set DRY_RUN=0 once tested."
fi

pids=()
stop_all() {
  trap - TERM INT
  log "stopping"
  for p in "${pids[@]}"; do kill -TERM "$p" 2>/dev/null || true; done
  wait || true
  exit 0
}
trap stop_all TERM INT

"/lib/nut/$UPS_DRIVER" -a "$UPS_NAME" -u root -F &
pids+=("$!")
sleep 3
/lib/nut/upsd -u root -F &
pids+=("$!")
sleep 2
/lib/nut/upsmon -p -F &
pids+=("$!")

set +e
wait -n "${pids[@]}"
rc=$?
log "a NUT process exited with code $rc; exiting so Docker restarts the container"
for p in "${pids[@]}"; do kill -TERM "$p" 2>/dev/null; done
wait
exit 1
