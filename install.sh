#!/bin/bash
# Run as root on the Zima from /DATA/AppData/zima-nut. Plugs zima-nut into ZimaOS's own NUT:
#   - /etc/upsd.users: user zimanut, allowed to set the UPS delays and send shutdown.return;
#   - /etc/upsmon.conf: SHUTDOWNCMD -> poweroff.sh (shutdown.return, then poweroff);
#   - /etc/upssched.conf: CMDSCRIPT -> upssched-cmd.sh (shutdown at CHARGE_LOW %), no 5-minute timer;
#   - /etc/systemd/system: zima-nut-check.timer runs "install.sh --heal" 5 min after boot and daily.
# The first run keeps the original files in backup/. ZimaOS keeps /etc in an overlay that survives
# reboots, but an update or a change of the UPS settings in the web UI may rewrite these files:
#   ./install.sh --check      reports whether everything is still in place (exit 1 if not)
#   ./install.sh --heal       --check; if it fails, install again and check again. Reports the
#                             result to HC_PING_URL (healthchecks.io) when settings.env sets it
#   ./install.sh --uninstall  puts the original files back and removes the timer
# The ZimaOS module (zima-nut.raw, installed with zpkg) carries these files read-only in
# /usr/share/zima-nut; its zima-nut.service runs "install.sh --deploy" from there, which copies them
# here and installs. Everything runs from here either way, so removing the module leaves a working
# setup; --heal copies the module's version when it is newer than the one here (VERSION).
set -u
DIR=/DATA/AppData/zima-nut
MODULE_DIR=/usr/share/zima-nut
PAYLOAD="install.sh poweroff.sh upssched-cmd.sh settings.example.env VERSION"
FILES="/etc/upsd.users /etc/upsmon.conf /etc/upssched.conf"
UNIT_DIR=/etc/systemd/system
SELF_DIR="$(cd "$(dirname "$0")" && pwd -P)"
[ "$(id -u)" = 0 ] || { echo "run as root (sudo -i)"; exit 1; }
[ "${1:-}" != --deploy ] || [ -d "$DIR" ] || mkdir -m 0755 "$DIR" || exit 1
cd "$DIR" || exit 1

# The value of a upsmon.conf directive, without any comment after it (fields split on blanks).
notifycmd()  { awk '$1 == "NOTIFYCMD" { print $2; exit }' /etc/upsmon.conf; }
notifyflag() { awk -v ev="$1" '$1 == "NOTIFYFLAG" && $2 == ev { print $3; exit }' /etc/upsmon.conf; }

check() {
  local bad=0
  ok()   { echo "  ok    $*"; }
  fail() { echo "  FAIL  $*"; bad=1; }
  # Without it the watcher falls back to DRY_RUN=1, and poweroff.sh to the default delays.
  [ -r settings.env ] || fail "no settings.env in $DIR"
  # shellcheck source=settings.example.env
  . ./settings.env
  : "${CHARGE_LOW:=30}" "${DRY_RUN:=1}" "${ONBATT_MAX_MIN:=20}"
  grep -q '^\[zimanut\]' /etc/upsd.users && ok "user zimanut in /etc/upsd.users" || fail "no user zimanut in /etc/upsd.users"
  grep -q "^SHUTDOWNCMD \"$DIR/poweroff.sh\"" /etc/upsmon.conf && ok "SHUTDOWNCMD is poweroff.sh" || fail "SHUTDOWNCMD is not $DIR/poweroff.sh"
  case "$(notifycmd)" in
    *upssched*) ok "NOTIFYCMD is upssched" ;;
    *) fail "NOTIFYCMD in /etc/upsmon.conf is not upssched" ;;
  esac
  for ev in ONBATT ONLINE COMMBAD COMMOK; do
    case "+$(notifyflag "$ev")+" in
      *+IGNORE+*) fail "NOTIFYFLAG $ev is IGNORE in /etc/upsmon.conf" ;;
      *+EXEC+*) ok "upsmon passes $ev to upssched" ;;
      *) fail "no NOTIFYFLAG $ev with EXEC in /etc/upsmon.conf" ;;
    esac
  done
  grep -q "^CMDSCRIPT $DIR/upssched-cmd.sh" /etc/upssched.conf && ok "CMDSCRIPT is upssched-cmd.sh" || fail "CMDSCRIPT is not $DIR/upssched-cmd.sh"
  grep -q '^AT ONBATT \* EXECUTE onbatt' /etc/upssched.conf && ok "ONBATT starts the charge watcher" || fail "no ONBATT rule in /etc/upssched.conf"
  grep -q 'START-TIMER' /etc/upssched.conf && fail "a ZimaOS timer is back in /etc/upssched.conf" || ok "no ZimaOS shutdown timer"
  for s in nut-driver@ups nut-server nut-monitor zima-nut-check.timer; do
    systemctl is-active -q "$s" && ok "$s active" || fail "$s not active"
  done
  local st; st="$(upsc ups@127.0.0.1 ups.status 2>/dev/null)"
  [ -n "$st" ] && ok "UPS status: $st, charge $(upsc ups@127.0.0.1 battery.charge 2>/dev/null)%" || fail "upsc cannot read the UPS"
  # A restart of upsmon ended the watcher of a lost UPS: another one, in a unit of its own, sends what was
  # not sent and decides whether the UPS is back.
  if [ -e /run/zima-nut-gone ] && flock -n /run/zima-nut-gone.lock true; then
    systemd-run -q --collect "$DIR/upssched-cmd.sh" gone || echo "  note  could not start the watcher of the lost UPS"
  fi
  local aged; aged="$(./upssched-cmd.sh battery)"
  [ -z "$aged" ] || echo "  note  the battery runs down ${aged% *} times as fast as on $(date -d "@${aged#* }" +%F): replace it, then run $DIR/upssched-cmd.sh new-battery"
  ./poweroff.sh --check >/dev/null && ok "UPS delays settable by zimanut" || fail "poweroff.sh --check failed"
  [ -n "${HC_PING_URL:-}" ] && ok "self-check reports to healthchecks.io" ||
    echo "  note  HC_PING_URL is empty: nobody hears about it if this setup breaks"
  [ "$DRY_RUN" = 1 ] && echo "  note  DRY_RUN=1: at ${CHARGE_LOW}% or after ${ONBATT_MAX_MIN} min it only logs" || ok "DRY_RUN=0: shuts down at ${CHARGE_LOW}% or after ${ONBATT_MAX_MIN} min on battery"
  return $bad
}

# $1: "" for success, "/fail" for failure; $2: the report, shown in the healthchecks.io event.
report() {
  # shellcheck source=settings.example.env
  . ./settings.env
  [ -n "${HC_PING_URL:-}" ] || return 0
  if command -v curl >/dev/null; then
    curl -fsS -m 15 --retry 3 --data-raw "$2" "$HC_PING_URL$1" >/dev/null 2>&1 && return 0
  elif command -v wget >/dev/null; then
    wget -q -T 15 -O /dev/null --post-data="$2" "$HC_PING_URL$1" 2>/dev/null && return 0
  fi
  logger -t zima-nut "could not reach healthchecks.io"
  return 1
}

do_install() {
  if [ ! -d backup ]; then
    # All originals or none: --uninstall relies on every file being there.
    rm -rf backup.tmp && mkdir backup.tmp || return 1
    for f in $FILES; do
      cp -p "$f" backup.tmp/ || { echo "could not back up $f: nothing changed"; rm -rf backup.tmp; return 1; }
    done
    mv backup.tmp backup || { echo "could not publish backup/: nothing changed"; return 1; }
    echo "originals saved to $DIR/backup/"
  fi
  # The driver config that last worked is kept in ups.conf.good. If the UPS stops answering and
  # /etc/ups.conf has changed since (a ZimaOS update, the web UI), the one that worked goes back.
  if upsc ups@127.0.0.1 ups.status >/dev/null 2>&1; then
    cp -p /etc/ups.conf ups.conf.good
  elif [ -f ups.conf.good ] && ! cmp -s ups.conf.good /etc/ups.conf; then
    # The replaced file stays here, so a change made on purpose is not lost.
    cp -p /etc/ups.conf ups.conf.replaced ||
      { echo "could not keep the current /etc/ups.conf: left it as it is"; return 1; }
    cp -p ups.conf.good /etc/ups.conf && echo "put back /etc/ups.conf that worked; the one it replaced is in $DIR/ups.conf.replaced"
    systemctl restart nut-driver@ups
    sleep 5
  fi
  [ -f /etc/ups.conf ] && grep -q '^\[ups\]' /etc/ups.conf ||
    { echo "/etc/ups.conf has no [ups] section: turn on the ZimaOS UPS driver first"; return 1; }
  [ -f settings.env ] || cp settings.example.env settings.env
  chmod 0600 settings.env # HC_PING_URL is in it; upsmon and upssched run as root on ZimaOS
  # Settings added by a newer version go to the end of settings.env with their default value.
  while IFS= read -r line; do
    case "$line" in
      [A-Z]*=*) grep -q "^${line%%=*}=" settings.env || { echo "$line" >>settings.env; echo "added ${line%%=*} to settings.env"; } ;;
    esac
  done <settings.example.env
  chmod 0755 install.sh poweroff.sh upssched-cmd.sh
  if [ ! -s upsd.pw ]; then
    (umask 077; head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' >upsd.pw)
  fi

  # upsd.users: replace our block, keep the rest. Born 0600: the passwords in it can cut the UPS
  # outlets; then readable by root and upsd's group only.
  (umask 077
  {
    sed '/^# zima-nut begin/,/^# zima-nut end/d' /etc/upsd.users
    echo
    echo "# zima-nut begin"
    echo "[zimanut]"
    echo "    password = $(cat upsd.pw)"
    echo "    actions = SET"
    echo "    instcmds = shutdown.return"
    echo "# zima-nut end"
  } | sed '/^$/N;/^\n$/D' >/etc/upsd.users.new) || return 1
  local upsd_group
  upsd_group="$(stat -c %G "/proc/$(pidof upsd | cut -d' ' -f1)" 2>/dev/null || echo root)"
  chown "root:$upsd_group" /etc/upsd.users.new
  chmod 0640 /etc/upsd.users.new
  mv /etc/upsd.users.new /etc/upsd.users

  sed -i "s|^SHUTDOWNCMD .*|SHUTDOWNCMD \"$DIR/poweroff.sh\"|" /etc/upsmon.conf
  # upsmon must hand ONBATT and ONLINE to upssched, or the charge watcher never starts.
  rm -f /etc/upsmon.conf.new # umask does not change the mode of one an interrupted run left
  case "$(notifycmd)" in
    *upssched*) ;;
    # The copy holds upsmon's password: umask 077 keeps it private until it is gone.
    *) (umask 077; { awk '$1 != "NOTIFYCMD"' /etc/upsmon.conf
         echo "NOTIFYCMD $(command -v upssched || echo /usr/sbin/upssched)"; } >/etc/upsmon.conf.new) &&
         cat /etc/upsmon.conf.new >/etc/upsmon.conf && rm -f /etc/upsmon.conf.new ;;
  esac
  for ev in ONBATT ONLINE COMMBAD COMMOK; do
    # Keep the flags already there (SYSLOG, WALL), drop IGNORE, add EXEC. ZimaOS separates the
    # fields with a tab, and a comment may follow: the line is written anew.
    local flags
    flags="$(notifyflag "$ev" | awk -F+ '{ for (i = 1; i <= NF; i++) if ($i != "" && $i != "IGNORE" && $i != "EXEC") o = o $i "+" } END { print o "EXEC" }')"
    case "+$(notifyflag "$ev")+" in
      *+IGNORE+*) ;;
      *+EXEC+*) continue ;;
    esac
    # cat > keeps the file's owner and mode.
    (umask 077; { awk -v ev="$ev" '!($1 == "NOTIFYFLAG" && $2 == ev)' /etc/upsmon.conf
      printf 'NOTIFYFLAG %s\t%s\n' "$ev" "$flags"; } >/etc/upsmon.conf.new) &&
      cat /etc/upsmon.conf.new >/etc/upsmon.conf && rm -f /etc/upsmon.conf.new
  done

  # Written whole, then moved: a half-written file could keep CMDSCRIPT but lose the ONBATT rule.
  cat >/etc/upssched.conf.new <<EOF
# Written by $DIR/install.sh. The original is in $DIR/backup/.
CMDSCRIPT $DIR/upssched-cmd.sh
PIPEFN /var/state/ups/upssched/upssched.pipe
LOCKFN /var/state/ups/upssched/upssched.lock
AT ONBATT * EXECUTE onbatt
AT ONLINE * EXECUTE online
AT LOWBATT * EXECUTE lowbatt
AT COMMBAD * EXECUTE commbad
AT COMMOK * EXECUTE commok
EOF
  mv /etc/upssched.conf.new /etc/upssched.conf

  cat >"$UNIT_DIR/zima-nut-check.service" <<EOF
[Unit]
Description=zima-nut: check the UPS setup, repair it, report to healthchecks.io
After=nut-monitor.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$DIR/install.sh --heal
EOF
  cat >"$UNIT_DIR/zima-nut-check.timer" <<EOF
[Unit]
Description=zima-nut: daily self-check

[Timer]
OnBootSec=5min
OnCalendar=daily
RandomizedDelaySec=30min
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload
  systemctl enable --now zima-nut-check.timer >/dev/null 2>&1
  rm -f uninstalled

  systemctl restart nut-server nut-monitor
  sleep 3
  echo "installed. Check:"
  check
}

# Copies the files of $1 into $DIR where they differ, each through a temporary file moved into
# place, so a script that is running keeps its old copy. CHANGED=1 if any file was copied.
copy_payload() {
  local f mode
  CHANGED=0
  for f in $PAYLOAD; do
    cmp -s "$1/$f" "$DIR/$f" && continue
    case "$f" in *.sh) mode=0755 ;; *) mode=0644 ;; esac
    if ! { cp "$1/$f" "$DIR/.$f.new" && chmod "$mode" "$DIR/.$f.new" && mv -f "$DIR/.$f.new" "$DIR/$f"; }; then
      rm -f "$DIR/.$f.new"
      echo "could not copy $f from $1 to $DIR"
      return 1
    fi
    CHANGED=1
  done
}

# True if version $1 is newer than $2; an empty $2 (an install from before 0.3.0) is older than any.
newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | tail -n 1)" = "$1" ]; }

# Copies the scripts from where this copy of install.sh is (the module's $MODULE_DIR, run by its
# zima-nut.service, or an unpacked ship.sh archive) under the lock, then installs from $DIR. A new
# version, a first install or one after --uninstall installs in full; the same version only heals.
deploy() {
  [ "$SELF_DIR" != "$(pwd -P)" ] || { echo "--deploy copies into $DIR from another folder: $MODULE_DIR or an unpacked archive"; return 2; }
  copy_payload "$SELF_DIR" || return 1
  [ "$CHANGED" = 0 ] || echo "copied the scripts of zima-nut $(cat VERSION) to $DIR"
  # The lock on fd 8 passes to the successor, so an --uninstall waiting for it runs after it.
  export ZIMA_NUT_LOCKED=1
  if [ "$CHANGED" = 1 ] || [ ! -d backup ] || [ -f uninstalled ]; then
    exec "$DIR/install.sh"
  fi
  exec "$DIR/install.sh" --heal
}

# $1: --updated when the scripts were just replaced by a newer version: install it in full.
heal() {
  local out rc
  # A self-check that was waiting for --uninstall to finish must not install everything again.
  [ ! -f uninstalled ] || { echo "uninstalled: nothing to heal"; return 0; }
  # A module newer than the scripts here, whose service did not run. Never an older one: a newer
  # version may have been shipped by hand.
  local modver
  modver="$(cat "$MODULE_DIR/VERSION" 2>/dev/null)"
  if [ "${1:-}" != --updated ] && [ -n "$modver" ] && newer "$modver" "$(cat VERSION 2>/dev/null)"; then
    # VERSION is copied last: a copy that failed halfway is tried again on the next run.
    if ! copy_payload "$MODULE_DIR"; then
      logger -t zima-nut "could not copy the scripts from the zima-nut module"
    elif [ "$CHANGED" = 1 ]; then
      logger -t zima-nut "the zima-nut module has version $modver: installing it"
      export ZIMA_NUT_LOCKED=1
      exec "$DIR/install.sh" --heal --updated
    fi
  fi
  out="$(check 2>&1)"
  rc=$?
  if [ "${1:-}" = --updated ]; then
    out="$out
--- installing the new version:
$(do_install 2>&1)"
    rc=$?
  elif [ $rc -ne 0 ]; then
    logger -t zima-nut "self-check failed, installing again"
    out="$out
--- installing again:
$(do_install 2>&1)"
    rc=$?
  fi
  if [ $rc -eq 0 ]; then
    logger -t zima-nut "self-check OK"
    # An ageing battery is told once, as a failure: only that makes healthchecks.io write. The next
    # self-check reports success again; the note stays in --check.
    # shellcheck source=settings.example.env
    . ./settings.env # check and do_install read it in subshells
    if [ "${WATCH_ALERT:-1}" = 1 ] && [ -n "${HC_PING_URL:-}" ] && [ ! -e battery-told ] && aged="$(./upssched-cmd.sh battery)" && [ -n "$aged" ]; then
      report /fail "The battery runs down ${aged% *} times as fast as on $(date -d "@${aged#* }" +%F): replace it, then run $DIR/upssched-cmd.sh new-battery
$out" && : >battery-told
    else
      report "" "$out"
    fi
  else
    logger -t zima-nut "self-check FAILED even after installing again: run $DIR/install.sh --check"
    report /fail "$out"
  fi
  echo "$out"
  return $rc
}

# Install, heal and uninstall take turns: an uninstall waits for a running self-check. A run that
# --deploy or --heal hands over to with exec inherits the lock on fd 8 and keeps it.
if [ "${ZIMA_NUT_LOCKED:-}" != 1 ]; then
  exec 8>/run/zima-nut-install.lock
  flock 8
fi
unset ZIMA_NUT_LOCKED

case "${1:-}" in
  --check) check; exit $? ;;
  --heal) heal "${2:-}"; exit $? ;;
  --deploy) deploy; exit $? ;;
  --uninstall)
    [ -d backup ] || { echo "no backup/ here, nothing to restore"; exit 1; }
    touch uninstalled # a self-check started before the timer went stops here
    systemctl disable --now zima-nut-check.timer >/dev/null 2>&1
    rm -f "$UNIT_DIR/zima-nut-check.service" "$UNIT_DIR/zima-nut-check.timer"
    systemctl daemon-reload
    bad=0
    for f in $FILES; do cp -p "backup/$(basename "$f")" "$f" || { echo "could not restore $f"; bad=1; }; done
    # A charge watcher of an outage in progress would still ask for a forced shutdown.
    pkill -f "upssched-cmd.sh (watch|gone)" || true
    rm -f /run/zima-nut-onbatt /run/zima-nut-gone /run/zima-nut-unsent
    systemctl restart nut-server nut-monitor || { echo "could not restart nut-server and nut-monitor: check them before removing $DIR"; bad=1; }
    [ $bad = 0 ] || exit 1
    echo "original ZimaOS files restored from backup/, self-check timer removed"
    [ ! -f ups.conf.replaced ] || echo "note: a self-check once replaced /etc/ups.conf; the replaced file is $DIR/ups.conf.replaced"
    exit 0 ;;
  "") do_install; exit $? ;;
  *) echo "usage: $0 [--check|--heal|--uninstall|--deploy]"; exit 2 ;;
esac
