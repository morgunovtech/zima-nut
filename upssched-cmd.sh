#!/bin/bash
# upssched's CMDSCRIPT (install.sh points /etc/upssched.conf here).
# On battery it watches battery.charge and asks upsmon for a forced shutdown at CHARGE_LOW %,
# or after ONBATT_MAX_MIN minutes on battery, whichever comes first.
# upsmon itself still shuts down on the UPS's low-battery flag (LB), whichever comes first.
# It also watches the UPS itself:
#   - no answer from it for REVIVE s while it is still on the USB bus: its USB device alone is reset and
#     the driver started again (revive), twice before the alert, then every REVIVE_AGAIN s;
#   - no answer from it for 2 min: /run/zima-nut-gone ("since usb": epoch seconds; usb is 1 when the
#     UPS is on the USB bus, 0 when it is not, ? when unknown) and an alert to healthchecks.io, once,
#     and again when it is back for a minute (WATCH_ALERT=0: the file and the log only);
#   - every outage of a minute or more goes to battery-runs: "start seconds first% last% load% full"
#     (load ? when the UPS does not tell it: such an outage is compared with nothing).
# By hand, or from another script, as root:
#   ./upssched-cmd.sh battery      "2.1 1798177667" when the battery runs down 2.1 times as fast as in
#                                  the outage that began then; nothing when it does not or cannot be told
#   ./upssched-cmd.sh new-battery  the battery was replaced: compare from here on
set -u
DIR=/DATA/AppData/zima-nut
# shellcheck source=settings.example.env
. "$DIR/settings.env"
: "${CHARGE_LOW:=30}" "${DRY_RUN:=1}" "${ONBATT_MAX_MIN:=20}" "${WATCH_ALERT:=1}" "${HC_PING_URL:=}" # defaults, should settings.env lack them
UPS=ups@127.0.0.1
OUTAGE=/run/zima-nut-onbatt # when the current outage began, in seconds since the epoch
GONE=/run/zima-nut-gone       # the UPS does not answer, and that has been said
CONTACT=/run/zima-nut-contact # when it last came back
UNSEEN=/run/zima-nut-unseen   # nobody saw the current outage begin
RESETS=/run/zima-nut-resets   # when the UPS was reset, one a line
UNSENT=/run/zima-nut-unsent   # the alert that has not gone out yet
BACK=/run/zima-nut-mains      # when mains last came back; after a boot, not before the boot
RUN=$DIR/battery-run RUNS=$DIR/battery-runs # the outage going on, and the finished ones
MUTE=120 STEADY=60 BOOTING=300 # s: silence worth telling, an answer worth trusting, a boot NUT may take
REVIVE=20 REVIVE_2=70 REVIVE_AGAIN=900 # s of silence before each try to bring a hung UPS back
SETTLE=40 RESETS_MAX=3 # s a driver may take to come up; resets an hour before the alert is due
RESTED=43200                   # s on mains after which the battery counts as full
UPS_CONF=/etc/ups.conf USB=/sys/bus/usb/devices UPTIME=/proc/uptime
log() { logger -t zima-nut "$*"; }
now() { date +%s; }
up() { local s; read -r s _ <"$UPTIME"; echo "${s%%.*}"; } # does not jump with the clock
number() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; }

answers() {
  local st
  st="$(timeout 5 upsc "$UPS" ups.status 2>/dev/null)" && [ -n "$st" ] || return 1
  case " $st " in *" WAIT "*) return 1 ;; esac # the driver has not read the UPS yet
}

usb_id() { # vendorid or productid from the section of this UPS in ups.conf
  sed -n "/^[[:space:]]*\[${UPS%@*}\]/,/^[[:space:]]*\[/s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"\{0,1\}\([0-9A-Fa-f]\{4\}\).*/\1/p" "$UPS_CONF" 2>/dev/null | head -n 1 | tr 'A-F' 'a-f'
}

# The UPS's folders on the USB bus, one a line. Fails when ups.conf does not name its vendor.
usb_dirs() {
  local v p d
  v="$(usb_id vendorid)" p="$(usb_id productid)"
  [ -n "$v" ] || return 1
  for d in "$USB"/*/idVendor; do
    d="${d%/idVendor}"
    [ "$(cat "$d/idVendor" 2>/dev/null)" = "$v" ] || continue
    [ -z "$p" ] || [ "$(cat "$d/idProduct" 2>/dev/null)" = "$p" ] || continue
    echo "$d"
  done
}

# Is the UPS on the USB bus? Known only if ups.conf names its vendor.
on_usb() {
  local dirs
  dirs="$(usb_dirs)" || { echo '?'; return; }
  if [ -n "$dirs" ]; then echo 1; else echo 0; fi
}

# A UPS can hang on USB: still on the bus, no data, and a restart of the driver alone does not help
# (2026-12-28, both times as a disk was plugged into the next port). What does: stop the driver, reset
# that one USB device, start the driver. Succeeds only if the reset was done; if not, the log says why.
revive() {
  local dir node unit="nut-driver@${UPS%@*}" no="no USB reset of the silent UPS:"
  if [ -e "$OUTAGE" ]; then log "$no on battery the driver is left alone"; return 1; fi
  if ! command -v python3 >/dev/null; then log "$no there is no python3"; return 1; fi
  if [ -z "$(usb_id productid)" ] || ! dir="$(usb_dirs)"; then
    log "$no ups.conf does not name its vendorid and productid"; return 1
  fi
  case "$dir" in
    '') log "$no it is not on the USB bus"; return 1 ;;
    *$'\n'*) log "$no two such devices are on the USB bus"; return 1 ;;
  esac
  node="$(printf '/dev/bus/usb/%03d/%03d' "$(cat "$dir/busnum")" "$(cat "$dir/devnum")" 2>/dev/null)"
  if [ ! -c "$node" ]; then log "$no $node is not there"; return 1; fi
  log "the UPS is on USB but does not answer: resetting its USB device and restarting the driver"
  (
    trap 'systemctl start --no-block "$unit"' EXIT # whatever happens here, the driver is started again
    trap 'exit 1' HUP INT TERM
    # A driver stuck on USB may not stop in time. The reset goes on: it is what frees such a driver.
    timeout 40 systemctl stop "$unit" || log "$unit did not stop in time"
    if [ -e "$OUTAGE" ]; then log "$no on battery the driver is left alone"; exit 1; fi
    # 0x5514 is USBDEVFS_RESET
    timeout 15 python3 -I -c 'import fcntl, os, sys; fcntl.ioctl(os.open(sys.argv[1], os.O_WRONLY), 0x5514, 0)' "$node" 2>/dev/null ||
      { log "the USB reset of $node failed"; exit 1; }
    now >>"$RESETS"
  )
}

# Resets in the last hour: a UPS that hangs again and again is news, though each reset helps.
resets() {
  local t n=0 hour
  hour=$(($(now) - 3600))
  while read -r t; do ! number "$t" || [ "$t" -lt $hour ] || n=$((n + 1)); done 2>/dev/null <"$RESETS"
  echo $n
}

alert() {
  if [ "$WATCH_ALERT" != 1 ] || [ -z "$HC_PING_URL" ]; then return 0; fi
  if command -v curl >/dev/null; then
    curl -fsS -m 15 --data-raw "$1" "$HC_PING_URL/fail" >/dev/null 2>&1
  else
    wget -q -T 15 -O /dev/null --post-data="$1" "$HC_PING_URL/fail" 2>/dev/null
  fi
}

# Started by COMMBAD. NUT restarts within seconds and comes up slowly after a boot: neither is news.
watch_gone() {
  local since usb began back="" text next=0 again wake quiet tried=0 reset="" ready=0
  exec 7>/run/zima-nut-gone.lock
  flock -w 10 7 || exit 0 # the one that holds it watches the same silence
  if [ ! -s "$GONE" ]; then
    since=$(now) began=$(up)
    # Neither the tries nor the 2 minutes begin before NUT has had its time after a boot.
    wake=$began
    [ "$wake" -ge $BOOTING ] || wake=$BOOTING
    while :; do
      if answers; then
        [ -n "$back" ] || back=$(up)
        # Noted before the lock goes: begin asks for the lock first, then for CONTACT.
        # After a reset one answer is not enough: a UPS that hangs again at once would be reset
        # for ever, and nobody told.
        if [ $tried = 0 ] || [ $(($(up) - back)) -ge $STEADY ]; then now >"$CONTACT"; exit 0; fi
      else
        back="" quiet=$(($(up) - wake))
        # After a reset the driver gets SETTLE s before the next try or the alert.
        [ $quiet -lt $MUTE ] || [ "$(up)" -lt $ready ] || break
        if [ "$(up)" -ge $ready ] && [ "$(resets)" -lt $RESETS_MAX ] &&
          { { [ $tried = 0 ] && [ $quiet -ge $REVIVE ]; } || { [ $tried = 1 ] && [ $quiet -ge $REVIVE_2 ]; }; }; then
          tried=$((tried + 1))
          if revive; then reset=1 ready=$(($(up) + SETTLE)); fi
        fi
      fi
      sleep 5
    done
    back=""
    usb=$(on_usb)
    case "$usb" in
      0) text="The UPS is not on the USB bus: check its cable and that it is switched on." ;;
      1) text="The UPS is on the USB bus but silent${reset:+, and a reset of its USB device did not help}: unplug its USB cable, wait 10 s and plug it back in. If that does not help, see journalctl -u nut-driver@ups." ;;
      *) text="Check its USB cable, then journalctl -u nut-driver@ups." ;;
    esac
    text="The Zima has not seen its UPS since $(date -d "@$since" '+%F %H:%M' 2>/dev/null || echo "$since"). In a power cut it will not shut down cleanly. $text"
    log "$text"
    echo "$text" >"$UNSENT"
    # Last: a watcher that takes over from here finds the text too.
    echo "$since $usb" >"$GONE.new" && mv -f "$GONE.new" "$GONE"
  fi
  again=$(($(up) + REVIVE_AGAIN))
  while :; do
    # No internet right now: tried again every minute while the UPS is gone.
    if [ -s "$UNSENT" ] && [ "$(up)" -ge "$next" ]; then
      read -r text <"$UNSENT"
      if alert "$text"; then rm -f "$UNSENT"; else next=$(($(up) + 60)); fi
    fi
    if answers; then
      [ -n "$back" ] || back=$(up)
      if [ $(($(up) - back)) -ge $STEADY ]; then
        rm -f "$GONE" "$UNSENT" # not sent by now: no news any more
        log "the UPS answers again"
        # The self-check says it is all right, if everything is.
        [ "$WATCH_ALERT" != 1 ] || systemctl start --no-block zima-nut-check.service
        exit 0
      fi
    else
      back=""
      if [ "$(up)" -ge "$again" ]; then
        revive
        again=$(($(up) + REVIVE_AGAIN))
      fi
    fi
    sleep 5
  done
}

# What the outage takes from the battery. On mains the driver says about 100 %; under load the voltage
# drops at once, and with it the reading. So the first % is taken 20 s into the outage, not at 0.
drain() { # charge, start of the outage, anything when the shutdown is due: no time for the load then
  local start="" secs first last n sum full load end=0 a b back
  secs=$(($(now) - $2))
  number "$1" && [ "$secs" -ge 20 ] || return 0
  [ ! -s "$RUN" ] || read -r start _ first last n sum full <"$RUN"
  if [ "$start" != "$2" ]; then
    first=$1 n=0 sum=0 full=yes
    [ ! -s "$RUNS" ] || read -r a b _ <<EOF
$(tail -n 1 "$RUNS")
EOF
    if number "${a:-}" && number "${b:-}"; then end=$((a + b)); fi
    # The last record ends where the Zima went down or stopped watching; mains came back later: BACK
    # says when, or, after a shutdown, some time before the boot.
    back="$(cat "$BACK" 2>/dev/null)"
    if number "$back" && [ "$back" -gt "$end" ]; then end=$back; fi
    # Not charged for long enough, or nobody watching when it began: no measure of the battery.
    if [ -e "$UNSEEN" ] || [ $(($2 - end)) -lt $RESTED ] || [ "$(up)" -lt $((RESTED + secs)) ]; then full=no; fi
  fi
  last=$1
  load=""
  [ -n "${3:-}" ] || load="$(timeout 5 upsc "$UPS" ups.load 2>/dev/null)"
  load="${load%%.*}"
  if number "$load"; then n=$((n + 1)) sum=$((sum + load)); fi
  echo "$2 $secs $first $last $n $sum $full" >"$RUN.new" && mv -f "$RUN.new" "$RUN" && sync "$RUN"
}
# One left by a shutdown is finished by the next caller. The record goes only once it is written down;
# a power loss in between leaves both, and the start tells that it is there already.
finish() (
  [ -s "$RUN" ] || exit 0
  exec 6>/run/zima-nut-record.lock
  flock -w 5 6 || exit 0
  load="?"
  read -r start secs first last n sum full <"$RUN" 2>/dev/null || exit 0
  if number "$start" && number "$secs" && number "$n" && [ "$secs" -ge 60 ] && ! grep -qs "^$start " "$RUNS"; then
    [ "$n" -eq 0 ] || load=$((sum / n))
    echo "$start $secs $first $last $load $full" >>"$RUNS" || { log "could not write $RUNS"; exit 0; }
    sync "$RUNS"
    log "outage of $secs s: battery $first% -> $last%, load $load%"
  fi
  rm -f "$RUN"
)
# For the callers that are not the watcher: while it runs, it finishes the outage itself.
finish_left() (
  exec 8>/run/zima-nut-watch.lock
  if flock "$@" 8 && [ ! -e "$OUTAGE" ]; then finish; else exit 1; fi
)

# Twice as fast once, or one and a half times twice in a row. Compared are only outages that say
# something: a full battery, 10 min or down to 50 %, a drop of 5 points at least, and an earlier one
# with the same load (within a tenth) or more that was not much shorter; of several, the slowest. One
# with nothing to compare it with says nothing, so it does not break "in a row" either.
battery() {
  finish_left -n
  [ -s "$RUNS" ] || return 0
  awk '
    $6 == "yes" && $5 ~ /^[0-9]+$/ && $2 > 0 && $3 - $4 >= 5 && ($2 >= 600 || $4 <= 50) {
      n++; at[n] = $1; t[n] = $2; load[n] = $5; rate[n] = ($3 - $4) / $2
      m = 0
      for (i = 1; i < n; i++) if (load[n] <= load[i] * 1.1 && t[i] >= t[n] * 0.8 && rate[n] / rate[i] > m) { m = rate[n] / rate[i]; r = at[i] }
      if (m) { was = x; x = m; ref = r }
    }
    END { if (x >= 2 || (x >= 1.5 && was >= 1.5)) printf "%.1f %d\n", x, ref }' "$RUNS"
}

# upsmon saw mains just before this outage: the UPS was not silent, and upsmon is not newly started.
begin() {
  local contact since silent=0
  finish
  flock -n /run/zima-nut-gone.lock true || silent=1
  contact="$(cat "$CONTACT" 2>/dev/null)"
  number "$contact" || contact=0
  since="$(systemctl show nut-monitor -p ActiveEnterTimestampMonotonic --value 2>/dev/null)"
  number "$since" || since=0
  if [ $(($(now) - contact)) -lt $MUTE ] || [ $(($(up) - since / 1000000)) -lt 60 ] ||
    [ $silent = 1 ]; then
    : >"$UNSEEN"
  else
    rm -f "$UNSEEN"
  fi
}

shut_down() {
  if [ "$DRY_RUN" = 1 ]; then
    log "DRY_RUN=1: $1, would ask upsmon for a forced shutdown"
  else
    log "$1: asking upsmon for a forced shutdown"
    /usr/sbin/upsmon -c fsd && { finish; exit 0; }
    log "upsmon did not take the forced shutdown: trying again in 20 s"
    return
  fi
  finish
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
      *) rm -f "$OUTAGE"; now >"$BACK"; finish; log "not on battery any more: charge watch stopped"; exit 0 ;;
    esac
    charge="$(upsc "$UPS" battery.charge 2>/dev/null)"
    charge="${charge%%.*}"
    # Time counts from the start of this outage (ONBATT writes it, ONLINE removes it), not from
    # when this watcher took the lock: mains may come back and go again between two polls.
    started="$(cat "$OUTAGE" 2>/dev/null)"
    case "$started" in ''|*[!0-9]*) started=$own_start ;; esac
    minutes=$(( ($(date +%s) - started) / 60 ))
    due=""
    if [ -n "$charge" ] && [ "$charge" -le "$CHARGE_LOW" ]; then
      due="battery at ${charge}% (limit ${CHARGE_LOW}%)"
    elif [ "$ONBATT_MAX_MIN" -gt 0 ] && [ "$minutes" -ge "$ONBATT_MAX_MIN" ]; then
      due="on battery for ${minutes} min (limit ${ONBATT_MAX_MIN} min), battery at ${charge:-?}%"
    fi
    drain "$charge" "$started" "$due"
    [ -z "$due" ] || shut_down "$due"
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
      begin
      date +%s >"$OUTAGE.tmp" && mv -f "$OUTAGE.tmp" "$OUTAGE" # never seen half-written
    fi
    log "mains lost, on battery: shutdown at ${CHARGE_LOW}% charge or after ${ONBATT_MAX_MIN} min unless mains returns"
    setsid "$0" watch </dev/null >/dev/null 2>&1 &
    ;;
  watch)   watch_charge ;;
  online)  rm -f "$OUTAGE"; now >"$BACK"; log "mains is back" ;;
  lowbatt) log "UPS reports low battery: upsmon shuts down now" ;;
  commbad)
    log "lost contact with the UPS"
    setsid "$0" gone </dev/null >/dev/null 2>&1 &
    ;;
  gone)    watch_gone ;;
  commok)  now >"$CONTACT"; log "contact with the UPS restored" ;;
  battery) battery ;;
  new-battery)
    # What the old one did, a shutdown's leftover included, goes with it.
    finish_left -w 60 || { echo "on battery now: run this again when mains is back"; exit 1; }
    now >"$BACK" # a new battery needs its hours on mains too
    if [ -s "$RUNS" ]; then cat "$RUNS" >>"$RUNS.old" || exit 1; fi
    rm -f "$RUNS" "$DIR/battery-told"
    echo "ok: the next long power cut is the new battery's measure"
    ;;
  *)       log "event: ${1:-none}" ;;
esac
exit 0
