#!/bin/bash
# Host-side driver (run as root on the Ubuntu GitHub runner): builds the
# Ubuntu arm64 root filesystem, installs prebuilt RK3399 kernel modules and
# board firmware, and decompresses zstd firmware files for the kernel.
set -euo pipefail

: "${ROOTFS:?ROOTFS dir required}"
: "${BASE_TARBALL:?BASE_TARBALL required}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETUP_SCRIPT="$REPO_DIR/scripts/rootfs-setup.sh"
HWCHECK_SCRIPT="$REPO_DIR/scripts/h3399pc-hwcheck.sh"

if [ -n "${KERNEL_RELEASE:-}" ]; then
  :
elif [ -n "${LINUX_DIR:-}" ] && [ -f "$LINUX_DIR/include/config/kernel.release" ]; then
  KERNEL_RELEASE="$(cat "$LINUX_DIR/include/config/kernel.release")"
else
  echo "ERROR: KERNEL_RELEASE or LINUX_DIR required" >&2
  exit 1
fi
echo "[*] KERNEL_RELEASE=$KERNEL_RELEASE"

rm -rf "$ROOTFS"
mkdir -p "$ROOTFS"
tar -xzpf "$BASE_TARBALL" -C "$ROOTFS"

# qemu-user: older images ship a static binary, newer Ubuntu ships a dynamic
# /usr/bin/qemu-aarch64 registered with binfmt_misc F flag (works in chroot)
if [ -x /usr/bin/qemu-aarch64-static ]; then
  cp /usr/bin/qemu-aarch64-static "$ROOTFS/usr/bin/qemu-aarch64-static"
fi
cp -L /etc/resolv.conf "$ROOTFS/etc/resolv.conf"

# make sure binfmt_misc is mounted and qemu-aarch64 is registered
if [ ! -e /proc/sys/fs/binfmt_misc/register ]; then
  mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc || true
fi
if [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
  update-binfmts --enable qemu-aarch64 2>/dev/null || true
fi
if [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
  systemctl restart systemd-binfmt.service 2>/dev/null || /usr/lib/systemd/systemd-binfmt 2>/dev/null || true
fi
ls -l /proc/sys/fs/binfmt_misc/ 2>/dev/null | head -20 || true

if ! chroot "$ROOTFS" /bin/true; then
  echo "ERROR: cannot execute arm64 binaries in chroot (qemu binfmt not active)" >&2
  exit 1
fi

mkdir -p "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev/pts"
mount -t proc proc "$ROOTFS/proc"
mount -t sysfs sysfs "$ROOTFS/sys"
mount --bind /dev "$ROOTFS/dev"
mount --bind /dev/pts "$ROOTFS/dev/pts"

cleanup() {
  set +e
  umount "$ROOTFS/dev/pts"
  umount "$ROOTFS/dev"
  umount "$ROOTFS/sys"
  umount "$ROOTFS/proc"
}
trap cleanup EXIT

printf '#!/bin/sh\nexit 101\n' > "$ROOTFS/usr/sbin/policy-rc.d"
chmod +x "$ROOTFS/usr/sbin/policy-rc.d"

cp "$SETUP_SCRIPT" "$ROOTFS/root/rootfs-setup.sh"
chmod +x "$ROOTFS/root/rootfs-setup.sh"

echo "[*] entering arm64 chroot ..."
chroot "$ROOTFS" /usr/bin/env DEBIAN_FRONTEND=noninteractive /bin/bash /root/rootfs-setup.sh

echo "[*] installing kernel modules into rootfs ..."
if [ -n "${MODULES_TAR:-}" ]; then
  [ -s "$MODULES_TAR" ] || { echo "ERROR: modules tarball missing: $MODULES_TAR" >&2; exit 1; }
  STAGE="$ROOTFS/tmp/modstage"
  rm -rf "$STAGE"
  mkdir -p "$STAGE"
  tar -I 'zstd -d -T0' -xf "$MODULES_TAR" -C "$STAGE"
  [ -d "$STAGE/lib/modules/$KERNEL_RELEASE" ] || { echo "ERROR: $KERNEL_RELEASE not in $MODULES_TAR" >&2; exit 1; }
  rm -rf "$ROOTFS/lib/modules/$KERNEL_RELEASE"
  mkdir -p "$ROOTFS/lib/modules"
  mv "$STAGE/lib/modules/$KERNEL_RELEASE" "$ROOTFS/lib/modules/$KERNEL_RELEASE"
  rm -rf "$STAGE"
else
  : "${LINUX_DIR:?LINUX_DIR or MODULES_TAR required}"
  make -C "$LINUX_DIR" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
    INSTALL_MOD_PATH="$ROOTFS" modules_install >/dev/null
fi
rm -f "$ROOTFS/lib/modules/$KERNEL_RELEASE/build" "$ROOTFS/lib/modules/$KERNEL_RELEASE/source"
[ -d "$ROOTFS/lib/modules/$KERNEL_RELEASE" ] || { echo "ERROR: modules for $KERNEL_RELEASE not installed" >&2; exit 1; }
depmod -a -b "$ROOTFS" "$KERNEL_RELEASE"

# Broadcom BCM4356A2 Bluetooth patch file (not shipped by linux-firmware)
if [ -n "${BCM_HCD:-}" ] && [ -s "$BCM_HCD" ]; then
  mkdir -p "$ROOTFS/lib/firmware/brcm"
  install -m644 "$BCM_HCD" "$ROOTFS/lib/firmware/brcm/BCM4356A2.hcd"
  echo "[*] installed BCM4356A2.hcd ($(stat -c %s "$BCM_HCD") bytes)"
fi

# Install bring-up helper
if [ -f "$HWCHECK_SCRIPT" ]; then
  mkdir -p "$ROOTFS/usr/local/bin"
  install -m755 "$HWCHECK_SCRIPT" "$ROOTFS/usr/local/bin/h3399pc-hwcheck"
fi

# Firmware decompression + symlink fixup.  Ubuntu 26.04 linux-firmware
# packages ship .zst-compressed files (and symlinks with a .zst suffix); the
# mainline RK3399 kernel here has CONFIG_FW_LOADER_COMPRESS disabled, so
# everything under the firmware tree must be uncompressed.
if [ -d "$ROOTFS/usr/lib/firmware" ]; then
  FW_DIR="$ROOTFS/usr/lib/firmware"
elif [ -d "$ROOTFS/lib/firmware" ]; then
  FW_DIR="$ROOTFS/lib/firmware"
else
  FW_DIR=""
fi
if [ -n "$FW_DIR" ]; then
  ZST_LINKS=$(find "$FW_DIR" -type l -name '*.zst' | wc -l)
  ZST_FILES=$(find "$FW_DIR" -type f -name '*.zst' | wc -l)
  echo "[*] firmware dir $FW_DIR: decompressing $ZST_FILES files, fixing $ZST_LINKS symlinks"
  if [ "$ZST_LINKS" -gt 0 ]; then
    find "$FW_DIR" -type l -name '*.zst' | while IFS= read -r l; do
      tgt="$(readlink "$l")"
      case "$tgt" in
        *.zst) tgt="${tgt%.zst}" ;;
      esac
      newl="${l%.zst}"
      rm -f "$l" "$newl"
      ln -s "$tgt" "$newl"
    done
  fi
  if [ "$ZST_FILES" -gt 0 ]; then
    find "$FW_DIR" -type f -name '*.zst' -print0 | xargs -0 -r -n1 zstd -d -q -f --rm
  fi
  LEFT=$(find "$FW_DIR" -name '*.zst' | wc -l)
  echo "[*] remaining .zst entries under firmware: $LEFT"
fi

rm -f "$ROOTFS/usr/bin/qemu-aarch64-static" "$ROOTFS/usr/sbin/policy-rc.d" "$ROOTFS/root/rootfs-setup.sh"
: > "$ROOTFS/etc/machine-id"
rm -rf "$ROOTFS/var/lib/apt/lists/"* "$ROOTFS/var/cache/apt/archives/"*.deb "$ROOTFS/tmp/"* "$ROOTFS/var/tmp/"* 2>/dev/null || true

echo "[*] Rootfs ready: $(du -sh "$ROOTFS" | cut -f1)"
echo "[*] Firmware symlink check:"
ls -l "$ROOTFS/lib/firmware/brcm/brcmfmac4356-sdio.bin" \
      "$ROOTFS/lib/firmware/brcm/brcmfmac4356-sdio.firefly,firefly-rk3399.txt" \
      "$ROOTFS/lib/firmware/brcm/BCM4356A2.hcd" 2>&1 || true