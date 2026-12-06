#!/bin/sh
# (Re)creates the zima-nut container from the zima-nut:local image and settings.env.
# settings.env is created from settings.example.env only when it does not exist yet,
# so shipping a new version never resets DRY_RUN or other live settings.
set -eu
cd "$(dirname "$0")"
[ -f settings.env ] || cp settings.example.env settings.env
docker rm -f zima-nut >/dev/null 2>&1 || true
docker run -d \
  --name zima-nut \
  --restart unless-stopped \
  --privileged \
  --pid host \
  -p 3493:3493 \
  -v /dev/bus/usb:/dev/bus/usb \
  --env-file settings.env \
  zima-nut:local
echo "zima-nut started. Logs: docker logs -f zima-nut"
