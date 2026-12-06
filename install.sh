#!/bin/bash
# Run as root on the Zima from /DATA/AppData/zima-nut. Plugs zima-nut into ZimaOS's own NUT:
#   - /etc/upsd.users: user zimanut, allowed to set the UPS delays and send shutdown.return;
#   - /etc/upsmon.conf: SHUTDOWNCMD -> poweroff.sh (shutdown.return, then poweroff);
#   - /etc/upssched.conf: CMDSCRIPT -> upssched-cmd.sh (shutdown at CHARGE_LOW %), no 5-minute timer.
# The first run keeps the original files in backup/. ZimaOS keeps /etc in an overlay that survives
# reboots, but an update or a change of the UPS settings in the web UI may rewrite these files:
#   ./install.sh --check      reports whether everything is still in place (exit 1 if not)
#   ./install.sh --uninstall  puts the original files back
set -u
DIR=/DATA/AppData/zima-nut
FILES="/etc/upsd.users /etc/upsmon.conf /etc/upssched.conf"
cd "$DIR" || exit 1
[ "$(id -u)" = 0 ] || { echo "run as root (sudo -i)"; exit 1; }

check() {
  local bad=0
  ok()   { echo "  ok    $*"; }
  fail() { echo "  FAIL  $*"; bad=1; }
  grep -q '^\[zimanut\]' /etc/upsd.users && ok "user zimanut in /etc/upsd.users" || fail "no user zimanut in /etc/upsd.users"
  grep -q "^SHUTDOWNCMD \"$DIR/poweroff.sh\"" /etc/upsmon.conf && ok "SHUTDOWNCMD is poweroff.sh" || fail "SHUTDOWNCMD is not $DIR/poweroff.sh"
  grep -q "^CMDSCRIPT $DIR/upssched-cmd.sh" /etc/upssched.conf && ok "CMDSCRIPT is upssched-cmd.sh" || fail "CMDSCRIPT is not $DIR/upssched-cmd.sh"
  grep -q 'START-TIMER' /etc/upssched.conf && fail "a ZimaOS timer is back in /etc/upssched.conf" || ok "no ZimaOS shutdown timer"
  for s in nut-driver@ups nut-server nut-monitor; do
    systemctl is-active -q "$s" && ok "$s active" || fail "$s not active"
  done
  local st; st="$(upsc ups@127.0.0.1 ups.status 2>/dev/null)"
  [ -n "$st" ] && ok "UPS status: $st, charge $(upsc ups@127.0.0.1 battery.charge 2>/dev/null)%" || fail "upsc cannot read the UPS"
  ./poweroff.sh --check >/dev/null && ok "UPS delays settable by zimanut" || fail "poweroff.sh --check failed"
  . ./settings.env
  [ "$DRY_RUN" = 1 ] && echo "  note  DRY_RUN=1: at ${CHARGE_LOW}% it only logs" || ok "DRY_RUN=0: shuts down at ${CHARGE_LOW}%"
  return $bad
}

case "${1:-}" in
  --check) check; exit $? ;;
  --uninstall)
    [ -d backup ] || { echo "no backup/ here, nothing to restore"; exit 1; }
    for f in $FILES; do cp -p "backup/$(basename "$f")" "$f"; done
    systemctl restart nut-server nut-monitor
    echo "original ZimaOS files restored from backup/"
    exit 0 ;;
  "") ;;
  *) echo "usage: $0 [--check|--uninstall]"; exit 2 ;;
esac

grep -q 'nutdrv_qx' /etc/ups.conf || { echo "/etc/ups.conf does not use nutdrv_qx: is the ZimaOS UPS driver set up?"; exit 1; }
[ -f settings.env ] || cp settings.example.env settings.env
chmod 0755 poweroff.sh upssched-cmd.sh
if [ ! -d backup ]; then
  mkdir backup
  for f in $FILES; do cp -p "$f" backup/; done
  echo "originals saved to $DIR/backup/"
fi
if [ ! -s upsd.pw ]; then
  (umask 077; head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' >upsd.pw)
fi

# upsd.users: replace our block, keep the rest.
{
  sed '/^# zima-nut begin/,/^# zima-nut end/d' /etc/upsd.users
  echo
  echo "# zima-nut begin"
  echo "[zimanut]"
  echo "    password = $(cat upsd.pw)"
  echo "    actions = SET"
  echo "    instcmds = shutdown.return"
  echo "# zima-nut end"
} | sed '/^$/N;/^\n$/D' >/etc/upsd.users.new
# Readable by root and upsd's group only: the passwords in it can cut the UPS outlets.
upsd_group="$(stat -c %G "/proc/$(pidof upsd | cut -d' ' -f1)" 2>/dev/null || echo root)"
chown "root:$upsd_group" /etc/upsd.users.new
chmod 0640 /etc/upsd.users.new
mv /etc/upsd.users.new /etc/upsd.users

sed -i "s|^SHUTDOWNCMD .*|SHUTDOWNCMD \"$DIR/poweroff.sh\"|" /etc/upsmon.conf

cat >/etc/upssched.conf <<EOF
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

systemctl restart nut-server nut-monitor
sleep 3
echo "installed. Check:"
check
