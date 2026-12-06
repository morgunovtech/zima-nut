#!/bin/sh
# Run on the Mac from the repo folder: packs what the Zima needs and copies it to the
# home folder of the ZimaOS user over SSH (asks the ZimaOS password).
# settings.env is never shipped: it lives only on the Zima.
set -eu
cd "$(dirname "$0")"
HOST="${1:-user@<zima-address>}"
ARCHIVE="${TMPDIR:-/tmp}/zima-nut.tar.gz"
COPYFILE_DISABLE=1 tar --format ustar -czf "$ARCHIVE" \
  Dockerfile settings.example.env start.sh entrypoint.sh probe.sh host-poweroff.sh upssched-cmd.sh
echo "packed $(wc -c <"$ARCHIVE" | tr -d ' ') bytes -> $ARCHIVE"
if ! scp "$ARCHIVE" "$HOST":zima-nut.tar.gz; then
  echo "retrying with the legacy scp protocol (-O)"
  scp -O "$ARCHIVE" "$HOST":zima-nut.tar.gz
fi
echo "copied to $HOST:~/zima-nut.tar.gz"
