# H3399PC (RK3399) Ubuntu 22.04 / 26.04 LTS 固件构建

用 GitHub Actions 在 Ubuntu runner 上为 H3399PC（RK3399，双 HDMI，Firefly-RK3399 同源板）编译 **Ubuntu 22.04.5 LTS (jammy)** 与 **Ubuntu 26.04.1 LTS (resolute)** 两个版本的 arm64 Rockchip 升级固件（`update.img`）。

## 思路

原厂 `RK3399_ubuntu_20230216.7z` 里的固件是 vendor Linux 4.4.167 + Ubuntu 18.04。本项目保留原厂 bootloader / 分区表 / 资源打包方式，用主线 Linux 6.12 LTS + 从原厂 DTB 逐项移植的板级设备树重新构建两个 LTS 版本的根文件系统。

| 部件 | 来源 |
| --- | --- |
| `MiniLoaderAll.bin` / `trust.img` / `uboot.img` / 分区表 | 原厂 20230216 固件原样保留 |
| 内核 | 主线 Linux 6.12 LTS（arm64 defconfig + 少量模块启用），板级设备树由 `patches/board-h3399pc-dts.patch` 基于主线 `rk3399-firefly.dts` 生成 `rk3399-h3399pc.dts` |
| LT8912B 驱动补丁 | `patches/lt8912b-fixed-mode.patch`（无 EDID 时回退 1920x1080@60，HDMI2 输出可用） |
| 根文件系统 | Ubuntu Base 22.04.5 / 26.04.1 arm64，chroot + qemu-user 内 `apt` 安装 systemd / SSH / networkd / bluez / ALSA 等 |
| WiFi/BT 固件 | 26.04 用拆分固件包（host 侧解压所有 `.zst`）；22.04 从 `linux-firmware` deb 只抽取 Broadcom/Cypress/Realtek 目录；`BCM4356A2.hcd` 从原厂 rootfs 提取 |
| 资源镜像 | 原厂 logo.bmp + 新 dtb 用 `resource_tool` 重打 |
| `boot.img` | `scripts/mkbootimg.py` 按原厂 Android bootimg v0 头打包 |
| 分区表微调 | `boot` 分区从 0x10000 扩为 0x20000 扇区（32→64 MB），其余不变 |

产物（发布在 Release 中，压缩为 `.zst`）：

- `H3399PC_Ubuntu2204_arm64_update.img.zst`（Ubuntu 22.04.5）
- `H3399PC_Ubuntu2604_arm64_update.img.zst`（Ubuntu 26.04.1）
- `SHA256SUMS.txt`

## 已移植的板级驱动

- **设备树**：`patches/board-h3399pc-dts.patch` 基于主线 `rk3399-firefly.dts` 生成 `rk3399-h3399pc.dts`，model 改为 H3399PC，保留 `compatible = "firefly,firefly-rk3399"` 以匹配 brcmfmac NVRAM。
- **HDMI 1**：DW-HDMI，使用 SoC 内置 DDC（`hdmi_i2c_xfer` pinctrl），`i2c3` 与原厂一样禁用；启用 `hdmi-sound`（i2s2 + HDMI codec）。
- **HDMI 2**：MIPI DSI1 → Lontium LT8912B（i2c2 0x48，reset GPIO2_A2，4-lane），下游接 `hdmi-connector` (display-connector) bridge；补丁修复无 DDC 时 `get_modes` 返回 0 的问题。
- **音频**：Everest ES8316（i2c1 0x10，MCLK 来自 SCLK_I2S_8CH_OUT，i2s1 simple-audio-card，功放使能 GPIO3_D6 gpio-hog 常开）。
- **WiFi**：AP6356S（BCM4356 SDIO，brcmfmac）；固件 `brcmfmac4356-sdio.bin/clm_blob`、`firefly,firefly-rk3399.txt`（指向 AP6356S NVRAM）；额外启用 RTW88 8821CU、RTL8XXXU、RTL8723BS、BT_HCIBTUSB。
- **蓝牙**：BCM4356A2，UART0 serdev（`brcm,bcm4345c5`，hci_uart + btbcm），reset/wake GPIO、RK808 32k 时钟；`BCM4356A2.hcd` 放入 `/lib/firmware/brcm/`；bluez 已安装并 enable。
- **通用外设**：eMMC、SD、SDIO0、千兆网（dwmac-rk）、USB2/3（dwc3/ehci/ohci）、Type-C fusb302、PCIe、RK808 PMIC/RTC、tsadc、串口 ttyS2。

## 默认账号与验证

- `root` / `root`
- `ubuntu` / `ubuntu`（有 sudo）
- SSH 允许密码登录；有线网 DHCP；串口 `ttyS2` 1500000 有 getty
- 首次挂载根分区自动 growfs
- 首启后可运行 `h3399pc-hwcheck` 查看 DRM 接口、声卡、WiFi/蓝牙、USB/PCIe 状态

## 刷机（USB / Loader 模式）

1. Windows 上装 `DriverAssitant_v4.5`（`A3399驱动.rar` 里有），Win10 需把 `rockusb.sys` 拷到 `C:\Windows\System32\drivers`。
2. 打开 `AndroidTool_Release2.58`，选“升级固件”页 → “固件”里选解压出来的 `.img`。
3. USB 线插主板指示灯旁的 USB3.0 口；按住烧录键（WIFI 天线孔 / 侧挡条处）再上电，工具出现“发现一个 LOADER 设备”。
4. 点“擦除Flash”，再点“升级”，等待“重启设备成功”。

## 手动触发构建

仓库 Actions 页面里 `Build H3399PC Ubuntu 22.04 & 26.04 firmware` → `Run workflow`，或直接向 `main` 推送新提交。内核产物有缓存（`h3399pc-kernel-v4-drv`），重跑时直接进入两个版本 rootfs 构建。

## 目录

- `.github/workflows/build.yml`：kernel job + 22.04/26.04 矩阵 rootfs job + release job
- `patches/board-h3399pc-dts.patch`：H3399PC 板级设备树补丁（基于主线 rk3399-firefly.dts）
- `patches/lt8912b-fixed-mode.patch`：LT8912B 驱动补丁
- `scripts/build-rootfs.sh`：宿主侧 chroot 构建 rootfs（安装模块、固件、解压 .zst）
- `scripts/rootfs-setup.sh`：chroot 内安装软件并配置 systemd / 网络 / 蓝牙 / 串口
- `scripts/mkbootimg.py` / `scripts/split_bootimg.py`：boot.img 打包/拆分
- `scripts/h3399pc-hwcheck.sh`：首启硬件自检脚本