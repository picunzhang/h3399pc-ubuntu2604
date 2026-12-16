#!/bin/bash
# Host-side driver (run as root on the Ubuntu GitHub runner): builds the
# Ubuntu 26.04.1 arm64 root filesystem and installs the fresh RK3399 kernel
# modules into it.
set -euo pipefail

: "${ROOTFS:?ROOTFS dir required}"
: "${BASE_TARBALL:?BASE_TARBALL required}"
: "${LINUX_DIR:?LINUX_DIR required}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETUP_SCRIPT="$REPO_DIR/scripts/rootfs-setup.sh"

KERNEL_RELEASE="$(cat "$LINUX_DIR/include/config/kernel.release")"
echo "[*] KERNEL_RELEASE=$KERNEL_RELEASE"

rm -rf "$ROOTFS"
mkdir -p "$ROOTFS"
tar -xzpf "$BASE_TARBALL" -C "$ROOTFS"

cp /usr/bin/qemu-aarch64-static "$ROOTFS/usr/bin/qemu-aarch64-static"
cp -L /etc/resolv.conf "$ROOTFS/etc/resolv.conf"

if [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
  update-binfmts --enable qemu-aarch64 || true
fi
ls -l /proc/sys/fs/binfmt_misc/ 2>/dev/null | head -20 || true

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
make -C "$LINUX_DIR" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
  INSTALL_MOD_PATH="$ROOTFS" modules_install >/dev/null
rm -f "$ROOTFS/lib/modules/$KERNEL_RELEASE/build" "$ROOTFS/lib/modules/$KERNEL_RELEASE/source"
depmod -a -b "$ROOTFS" "$KERNEL_RELEASE"

rm -f "$ROOTFS/usr/bin/qemu-aarch64-static" "$ROOTFS/usr/sbin/policy-rc.d" "$ROOTFS/root/rootfs-setup.sh"
: > "$ROOTFS/etc/machine-id"
rm -rf "$ROOTFS/var/lib/apt/lists/"* "$ROOTFS/var/cache/apt/archives/"*.deb "$ROOTFS/tmp/"* "$ROOTFS/var/tmp/"* 2>/dev/null || true

echo "[*] Rootfs ready: $(du -sh "$ROOTFS" | cut -f1)"
