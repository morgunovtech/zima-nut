#!/bin/sh
# Run on the Mac from the repo folder: ./ship.sh user@zima-address (or set ZIMA_HOST).
# Packs what the Zima needs and copies it over SSH (asks the ZimaOS password) to
# /tmp/zima-nut/zima-nut.tar.gz: the home folder of ZimaOS users (/DATA) belongs to root. The folder
# is the SSH user's own and private, so no other local user can swap the archive before root runs it.
# settings.env and upsd.pw are never shipped: they live only on the Zima.
set -eu
cd "$(dirname "$0")"
HOST="${1:-${ZIMA_HOST:-}}"
[ -n "$HOST" ] || { echo "usage: $0 user@zima-address (or set ZIMA_HOST)"; exit 2; }
ARCHIVE="${TMPDIR:-/tmp}/zima-nut.tar.gz"
COPYFILE_DISABLE=1 tar --format ustar -czf "$ARCHIVE" \
  install.sh poweroff.sh upssched-cmd.sh settings.example.env
echo "packed $(wc -c <"$ARCHIVE" | tr -d ' ') bytes -> $ARCHIVE"
# shellcheck disable=SC2016 # expanded on the Zima
ssh "$HOST" 'umask 077; d=/tmp/zima-nut; mkdir -p "$d" 2>/dev/null
  if [ ! -d "$d" ] || [ -h "$d" ] || [ ! -O "$d" ]; then echo "$d is not yours: remove it as root" >&2; exit 1; fi
  chmod 700 "$d" && cat >"$d/zima-nut.tar.gz"' <"$ARCHIVE"
echo "copied to $HOST:/tmp/zima-nut/zima-nut.tar.gz"
