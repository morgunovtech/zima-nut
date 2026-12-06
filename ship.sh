#!/bin/sh
# Run on the Mac from the repo folder: ./ship.sh user@zima-address (or set ZIMA_HOST).
# Packs what the Zima needs and copies it to /tmp on the Zima over SSH (asks the ZimaOS password).
# /tmp, because the home folder of ZimaOS users (/DATA) belongs to root.
# settings.env and upsd.pw are never shipped: they live only on the Zima.
set -eu
cd "$(dirname "$0")"
HOST="${1:-${ZIMA_HOST:-}}"
[ -n "$HOST" ] || { echo "usage: $0 user@zima-address (or set ZIMA_HOST)"; exit 2; }
ARCHIVE="${TMPDIR:-/tmp}/zima-nut.tar.gz"
COPYFILE_DISABLE=1 tar --format ustar -czf "$ARCHIVE" \
  install.sh poweroff.sh upssched-cmd.sh settings.example.env
echo "packed $(wc -c <"$ARCHIVE" | tr -d ' ') bytes -> $ARCHIVE"
if ! scp "$ARCHIVE" "$HOST":/tmp/zima-nut.tar.gz; then
  echo "retrying with the legacy scp protocol (-O)"
  scp -O "$ARCHIVE" "$HOST":/tmp/zima-nut.tar.gz
fi
echo "copied to $HOST:/tmp/zima-nut.tar.gz"
