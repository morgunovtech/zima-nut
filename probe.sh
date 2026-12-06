#!/bin/bash
# Finds a nutdrv_qx subdriver that talks to the UPS. Run it while the zima-nut service is
# stopped (two drivers cannot hold one USB device):
#   docker run --rm --privileged -v /dev/bus/usb:/dev/bus/usb --entrypoint probe.sh zima-nut:local       # armac
#   docker run --rm --privileged -v /dev/bus/usb:/dev/bus/usb --entrypoint probe.sh zima-nut:local all   # every subdriver
set -u
VID="${UPS_VENDORID:-0925}"
PID="${UPS_PRODUCTID:-1234}"
WORK=/tmp/probe
mkdir -p "$WORK/state"
export NUT_CONFPATH="$WORK" NUT_STATEPATH="$WORK/state"

echo "== $(/lib/nut/nutdrv_qx -V 2>&1 | grep -m1 "Network UPS Tools")"
echo "== USB devices"
lsusb
if ! lsusb -d "$VID:$PID" >/dev/null 2>&1; then
  echo "!! no USB device $VID:$PID. Check the cable (it must be the UPS's USB port), then lsusb on the host."
  exit 2
fi
lsusb -v -d "$VID:$PID" 2>/dev/null | grep -E 'idVendor|idProduct|iManufacturer|iProduct|bcdDevice|bEndpointAddress|wMaxPacketSize' | sed 's/^ */   /'

echo "== nut-scanner -U"
nut-scanner -U 2>/dev/null

try() {
  local sub="$1" proto="${2:-}"
  {
    echo "[probe]"
    echo "  driver = \"nutdrv_qx\""
    echo "  port = \"auto\""
    echo "  subdriver = \"$sub\""
    echo "  vendorid = \"$VID\""
    echo "  productid = \"$PID\""
    [ -n "$proto" ] && echo "  protocol = \"$proto\""
  } >"$WORK/ups.conf"
  echo
  echo "== subdriver=$sub protocol=${proto:-auto} (up to 120 s)"
  local out
  out="$(timeout 120 /lib/nut/nutdrv_qx -a probe -u root -d 1 2>&1)"
  if grep -q '^ups.status:' <<<"$out"; then
    echo "$out" | grep -E '^(device|driver\.(name|version|parameter\.(subdriver|protocol))|ups|input|output|battery)\.' | sort
    echo
    echo ">> WORKS: UPS_SUBDRIVER=$sub${proto:+ UPS_PROTOCOL=$proto}"
    return 0
  fi
  echo "$out" | tail -n 6 | sed 's/^/   /'
  echo ">> no answer with $sub${proto:+/$proto}"
  return 1
}

try armac && exit 0
try armac megatec && exit 0
if [ "${1:-}" = all ]; then
  for sub in fabula fuji hunnox krauler cypress phoenix phoenixtec ippon ablerex; do
    try "$sub" && exit 0
  done
fi
echo
echo "!! no subdriver of this NUT build answered. Send this whole output."
exit 1
