#!/bin/bash
# Runs INSIDE the arm64 Ubuntu chroot (22.04 jammy or 26.04 resolute) via
# qemu-user/binfmt on the GitHub runner.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8

. /etc/os-release
DISTRO_VERSION="${VERSION_ID:-unknown}"
CODENAME="${VERSION_CODENAME:-unknown}"
echo "[rootfs] Ubuntu $DISTRO_VERSION ($CODENAME)"

# Ubuntu Base 22.04 only ships a minimal sources.list; make sure the
# components needed below (universe etc.) are available.
if [ "$DISTRO_VERSION" = "22.04" ]; then
  cat > /etc/apt/sources.list <<'SRC'
deb http://ports.ubuntu.com/ubuntu-ports/ jammy main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports/ jammy-updates main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports/ jammy-security main restricted universe multiverse
SRC
  rm -f /etc/apt/sources.list.d/ubuntu.sources
fi

echo "[rootfs] apt-get update"
apt-get update -q

echo "[rootfs] installing packages"
# jammy ships systemd-resolved inside the systemd package; resolute has it separate.
PACKAGES=(
  systemd systemd-sysv systemd-timesyncd udev dbus kmod
  libpam-systemd openssh-server sudo locales tzdata ca-certificates
  curl wget nano less ethtool
  iproute2 iputils-ping usbutils pciutils lsb-release
  bash-completion rsync unzip zip e2fsprogs parted
  wpasupplicant iw rfkill bluez alsa-utils i2c-tools
)
if apt-cache show systemd-resolved >/dev/null 2>&1; then
  PACKAGES+=(systemd-resolved)
fi
# apt mirrors occasionally reference a package version that has already been
# rotated out of the pool (404); refresh the index and retry once.
if ! apt-get install -y -q --no-install-recommends -o Acquire::Retries=3 "${PACKAGES[@]}"; then
  echo "[rootfs] apt install failed, refreshing indexes and retrying once"
  sleep 20
  apt-get update -q
  apt-get install -y -q --no-install-recommends -o Acquire::Retries=3 "${PACKAGES[@]}"
fi

# WiFi / BT firmware.
# - Resolute (26.04) ships split linux-firmware-* packages with .zst files
#   (the runner's build-rootfs.sh decompresses them after the chroot exits).
# - Jammy (22.04) only has the monolithic linux-firmware deb; download it and
#   copy just the Broadcom/Cypress and Realtek directories we need.
if apt-cache show linux-firmware-realtek >/dev/null 2>&1; then
  apt-get install -y -q --no-install-recommends linux-firmware-realtek
fi
if apt-cache show linux-firmware-broadcom-wireless >/dev/null 2>&1; then
  apt-get install -y -q --no-install-recommends linux-firmware-broadcom-wireless
else
  echo "[rootfs] extracting selected firmware from monolithic linux-firmware"
  cd /tmp
  rm -rf /tmp/lfw /tmp/linux-firmware_*.deb
  apt-get download -q linux-firmware
  mkdir -p /tmp/lfw
  dpkg-deb -x /tmp/linux-firmware_*.deb /tmp/lfw
  mkdir -p /lib/firmware
  for d in brcm cypress rtw88 rtlwifi; do
    if [ -d "/tmp/lfw/lib/firmware/$d" ]; then
      cp -a "/tmp/lfw/lib/firmware/$d" /lib/firmware/
    fi
  done
  rm -rf /tmp/lfw /tmp/linux-firmware_*.deb
  cd /
fi

# hostname / hosts
echo "h3399pc" > /etc/hostname
cat > /etc/hosts <<'HOSTS'
127.0.0.1 localhost
127.0.1.1 h3399pc
::1 ip6-localhost ip6-loopback
HOSTS

# timezone
ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime
echo "Asia/Shanghai" > /etc/timezone

# locales
if [ -f /etc/locale.gen ]; then
  sed -i -E 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
  sed -i -E 's/^# *zh_CN.UTF-8 UTF-8/zh_CN.UTF-8 UTF-8/' /etc/locale.gen
  grep -q '^en_US.UTF-8 UTF-8' /etc/locale.gen || echo 'en_US.UTF-8 UTF-8' >> /etc/locale.gen
  grep -q '^zh_CN.UTF-8 UTF-8' /etc/locale.gen || echo 'zh_CN.UTF-8 UTF-8' >> /etc/locale.gen
fi
locale-gen en_US.UTF-8 zh_CN.UTF-8 >/dev/null 2>&1 || true
cat > /etc/default/locale <<'LOCALE'
LANG=en_US.UTF-8
LOCALE

# default accounts: root/root, ubuntu/ubuntu (change after first login!)
echo "root:root" | chpasswd
if ! id ubuntu >/dev/null 2>&1; then
  useradd -m -u 1000 -s /bin/bash -G sudo,adm,dialout,cdrom,audio,video,plugdev,input,netdev ubuntu \
    || useradd -m -s /bin/bash -G sudo ubuntu
fi
echo "ubuntu:ubuntu" | chpasswd

# ssh: allow password login
mkdir -p /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/60-h3399pc.conf <<'SSH'
PasswordAuthentication yes
PermitRootLogin yes
SSH
ssh-keygen -A >/dev/null 2>&1 || true

# networking: systemd-networkd DHCP on eth*/en*
cat > /etc/systemd/network/20-wired.network <<'NET'
[Match]
Name=e*
[Network]
DHCP=yes
NET
ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

# enable services offline (also add explicit wants symlinks as a fallback)
systemctl enable systemd-networkd.service systemd-resolved.service systemd-timesyncd.service ssh.service >/dev/null 2>&1 || true
systemctl enable bluetooth.service >/dev/null 2>&1 || true
mkdir -p /etc/systemd/system/multi-user.target.wants /etc/systemd/system/sockets.target.wants
for s in ssh.service systemd-networkd.service systemd-resolved.service systemd-timesyncd.service bluetooth.service; do
  if [ -e "/lib/systemd/system/$s" ]; then
    ln -sf "/lib/systemd/system/$s" "/etc/systemd/system/multi-user.target.wants/$s"
  fi
done
if [ -e /lib/systemd/system/systemd-networkd.socket ]; then
  ln -sf /lib/systemd/system/systemd-networkd.socket /etc/systemd/system/sockets.target.wants/systemd-networkd.socket
fi

# serial console on ttyS2 (RK3399 UART2)
mkdir -p /etc/systemd/system/getty.target.wants
ln -sf /lib/systemd/system/serial-getty@.service /etc/systemd/system/getty.target.wants/serial-getty@ttyS2.service

# fstab: kernel mounts root via PARTUUID from parameter.txt; grow fs to fill partition
cat > /etc/fstab <<'FSTAB'
PARTUUID=614e0000-0000-4b53-8000-1d28000054a9  /  ext4  defaults,noatime,x-systemd.growfs  0  1
FSTAB

# empty machine-id -> regenerated on first boot
: > /etc/machine-id

apt-get clean
rm -rf /var/lib/apt/lists/*
echo "[rootfs] setup finished"