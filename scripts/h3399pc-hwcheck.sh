#!/bin/bash
# H3399PC hardware bring-up report. Run after first boot: h3399pc-hwcheck
echo "=== OS ==="
. /etc/os-release 2>/dev/null || true
echo "${PRETTY_NAME:-unknown} (kernel $(uname -r))"
echo
echo "=== DRM connectors ==="
for s in /sys/class/drm/card*-*/status; do
  [ -e "$s" ] || continue
  echo "$(basename "$(dirname "$s")"): $(cat "$s")"
done
echo
echo "=== Sound cards ==="
cat /proc/asound/cards 2>/dev/null || true
aplay -l 2>/dev/null | sed -n '1,24p' || true
echo
echo "=== Network interfaces ==="
ip -brief link 2>/dev/null || true
echo
echo "=== WiFi ==="
iw dev 2>/dev/null || true
echo
echo "=== Bluetooth ==="
hciconfig -a 2>/dev/null | sed -n '1,24p' || bluetoothctl list 2>/dev/null || true
echo
echo "=== USB ==="
lsusb 2>/dev/null || true
echo
echo "=== PCIe ==="
lspci 2>/dev/null || true
echo
echo "=== Board firmware files ==="
ls -l /lib/firmware/brcm/brcmfmac4356-sdio.bin \
      /lib/firmware/brcm/brcmfmac4356-sdio.firefly,firefly-rk3399.txt \
      /lib/firmware/brcm/BCM4356A2.hcd 2>&1 || true
echo
echo "=== Recent kernel errors ==="
dmesg --level=err 2>/dev/null | tail -n 20 || true