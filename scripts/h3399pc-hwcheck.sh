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
