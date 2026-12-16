#!/bin/bash
# Runs as root on the runner: builds rootfs.img, packages the Rockchip
# update.img, and emits ::error:: annotations on failure so the job page
# shows what went wrong without needing to open the raw log.
set -Eeo pipefail
cd "$WORK"

fail() { echo "::error::$*"; exit 1; }

dump_log() {
  local f="$1" tag="$2"
  while IFS= read -r line; do
    echo "::error::$tag: ${line//%/ %25}"
  done < <(tail -n 25 "$f" 2>/dev/null)
}

echo "[*] rootfs size ..."
USED=$(du -sm rootfs | cut -f1) || fail "du rootfs failed"
[ -n "$USED" ] || fail "du rootfs returned empty"
SIZE=$(( (USED + USED/4 + 300 + 63)/64*64 ))
echo "rootfs used=${USED}M -> ext4 image ${SIZE}M"

rm -f rootfs.img
truncate -s "${SIZE}M" rootfs.img || fail "truncate rootfs.img failed"
if ! mke2fs -t ext4 -F -L linuxroot -d rootfs rootfs.img > mke2fs.log 2>&1; then
  dump_log mke2fs.log "mke2fs"
  fail "mke2fs failed"
fi
chown --reference="$WORK" rootfs.img || true
rm -rf rootfs
echo "[*] rootfs.img built: $(stat -c %s rootfs.img) bytes"

rm -rf pkg
mkdir -p pkg/Image
cp board/MiniLoaderAll.bin board/trust.img board/uboot.img pkg/Image/
cp boot_new.img pkg/Image/boot.img
cp rootfs.img pkg/Image/rootfs.img
sed 's/0x00010000@0x0000a000(boot)/0x00020000@0x0000a000(boot)/' board/parameter.txt > pkg/Image/parameter.txt
grep -q '0x00020000@0x0000a000(boot)' pkg/Image/parameter.txt || fail "parameter.txt boot partition patch failed"
cat > pkg/package-file <<'PKG'
package-file	package-file
bootloader	Image/MiniLoaderAll.bin
parameter	Image/parameter.txt
trust	Image/trust.img
uboot	Image/uboot.img
boot	Image/boot.img
rootfs:grow	Image/rootfs.img
PKG
ls -l pkg pkg/Image

echo "[*] afptool -pack ..."
if ! (cd pkg && "$WORK/afptool" -pack ./ "$WORK/update_raw.img") > afptool.log 2>&1; then
  dump_log afptool.log "afptool"
  fail "afptool -pack failed"
fi
[ -s update_raw.img ] || fail "update_raw.img missing or empty"
echo "[*] update_raw.img: $(stat -c %s update_raw.img) bytes"

echo "[*] rkImageMaker ..."
if ! "$WORK/rkImageMaker" -RK3399 pkg/Image/MiniLoaderAll.bin update_raw.img \
      H3399PC_Ubuntu2604_arm64_update.img -os_type:androidos > rkImageMaker.log 2>&1; then
  dump_log rkImageMaker.log "rkImageMaker"
  fail "rkImageMaker pack failed"
fi
[ -s H3399PC_Ubuntu2604_arm64_update.img ] || fail "final update.img missing"
ls -l H3399PC_Ubuntu2604_arm64_update.img
rm -rf pkg rootfs.img update_raw.img
echo "[*] packaging done"
