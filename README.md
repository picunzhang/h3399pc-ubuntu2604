# H3399PC (RK3399) Ubuntu 26.04 LTS 固件构建

用 GitHub Actions 在 Ubuntu runner 上为 H3399PC（RK3399，双 HDMI，Firefly RK3399 同源板）编译 **Ubuntu 26.04.1 LTS (resolute) arm64** 的 Rockchip 升级固件（`update.img`）。

## 思路

原厂 `RK3399_ubuntu_20230216.7z` 里的固件是 2016 年的 vendor Linux 4.4.167 + Ubuntu 18.04，跑不动 Ubuntu 26.04（systemd 259 需要 cgroup v2 / 新内核）。因此：

| 部件 | 来源 |
| --- | --- |
| `MiniLoaderAll.bin` / `trust.img` / `uboot.img` / 分区表 | 原厂 20230216 固件原样保留 |
| 内核 | 主线 Linux 6.12 LTS（arm64 defconfig），`rockchip/rk3399-firefly.dtb` 由原厂 dtb 同源的 Firefly RK3399 板级设备树生成 |
| 根文件系统 | Ubuntu Base 26.04.1 arm64，chroot + qemu-user-static 内 `apt` 安装 systemd / SSH / networkd 等 |
| 资源镜像 | 原厂 logo.bmp + 新 dtb 用 `resource_tool` 重打 |
| `boot.img` | `scripts/mkbootimg.py` 按原厂 Android bootimg v0 头（page 2048, kernel 0x10008000, second 0x10f00000, tags 0x10000100）打包 |
| 分区表微调 | 把 `boot` 分区从 0x10000 扇区（32 MB）扩为 0x20000 扇区（64 MB），`backup`、`rootfs` 偏移不变 |

产物：`H3399PC_Ubuntu2604_arm64_update.img`（RKFW 容器，可用 AndroidTool / RKDevTool 的“升级”或“固件”页直接刷入），压缩为 `.zst` 后发布在本仓库的 Release 里。

## 默认账号

- `root` / `root`
- `ubuntu` / `ubuntu`（有 sudo）
- SSH 允许密码登录；有线网 DHCP；串口 `ttyS2` 1500000 波特率有 systemd getty
- 首次挂载根分区时 `systemd-growfs` 自动扩展到整盘

## 刷机（USB / Loader 模式）

1. Windows 上装 `DriverAssitant_v4.5`（`A3399驱动.rar` 里有），Win10 需把 `rockusb.sys` 拷到 `C:\Windows\System32\drivers`。
2. 打开 `AndroidTool_Release2.58`，选“升级固件”页 → “固件”里选解压出来的 `.img`。
3. USB 线插主板指示灯旁的 USB3.0 口；按住烧录键（WIFI 天线孔 / 侧挡条处）再上电，工具出现“发现一个 LOADER 设备”。
4. 点“擦除Flash”，再点“升级”，等待“重启设备成功”。

## 手动触发构建

仓库 Actions 页面里 `Build H3399PC Ubuntu 26.04 firmware` → `Run workflow`，或者直接向 `main` 推送新提交。

## 目录

- `.github/workflows/build.yml`：完整 CI 构建流程
- `scripts/build-rootfs.sh`：宿主侧 chroot 构建 Ubuntu Base 26.04.1 根文件系统
- `scripts/rootfs-setup.sh`：chroot 内安装软件并配置 systemd / 网络 / 串口
- `scripts/mkbootimg.py`：Android bootimg v0 打包
- `scripts/split_bootimg.py`：从原厂 boot.img 拆出 resource.img
