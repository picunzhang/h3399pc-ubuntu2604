#!/bin/bash
# Runs INSIDE the arm64 Ubuntu 26.04 chroot (via qemu-user/binfmt).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8

echo "[rootfs] apt-get update"
apt-get update -q

echo "[rootfs] installing packages"
apt-get install -y -q --no-install-recommends \
  systemd systemd-sysv systemd-resolved systemd-timesyncd udev dbus kmod \
  libpam-systemd openssh-server sudo locales tzdata ca-certificates \
  curl wget nano vim-tiny less ethtool \
  iproute2 iputils-ping usbutils pciutils lsb-release \
  bash-completion rsync unzip zip e2fsprogs parted \
  wpasupplicant iw rfkill linux-firmware-realtek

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

# enable services offline
systemctl enable systemd-networkd.service systemd-resolved.service systemd-timesyncd.service ssh.service >/dev/null 2>&1 || true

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
