# NUT for a Richcomm-based UPS (Hikvision DS-UPS2000, USB 0925:1234) on ZimaOS.
# ZimaOS's own UPS feature only runs usbhid-ups; this UPS needs nutdrv_qx.
FROM ubuntu:24.04

# nut-server: drivers, upsd, nut-scanner; nut-client: upsmon, upssched, upsc, upscmd.
# libusb-1.0-0-dev only provides the libusb-1.0.so symlink nut-scanner dlopen()s.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      nut-server nut-client usbutils libusb-1.0-0-dev \
 && rm -rf /var/lib/apt/lists/*

COPY entrypoint.sh probe.sh host-poweroff.sh upssched-cmd.sh /usr/local/bin/
RUN chmod 0755 /usr/local/bin/entrypoint.sh /usr/local/bin/probe.sh \
               /usr/local/bin/host-poweroff.sh /usr/local/bin/upssched-cmd.sh

HEALTHCHECK --interval=30s --timeout=10s --start-period=90s --retries=3 \
  CMD upsc "${UPS_NAME:-hikvision}@127.0.0.1" ups.status >/dev/null 2>&1 || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
