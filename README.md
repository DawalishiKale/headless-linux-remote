# headless-linux-remote

面向无显示器 Ubuntu X11 工作站与 Windows WSL2 笔记本的局域网远程访问工具集与配置手册，覆盖纯软件虚拟显示器、无头防休眠、RustDesk 高清直连/自建中继，以及双机开启 Clash TUN 时的 WSL2 互通配置。

## 包含内容

- **Linux 纯软件虚拟显示器与窗口迁移**（`scripts/vscreen`、`scripts/virtual-display.sh`）：通过 Linux DRM/KMS 强制激活核显空闲接口（如 `HDMI-A-1`），支持在有实体屏（`2560×1600`）与无实体屏（`1920×990`）模式间切换，自动设为主屏并迁移、适配所有已打开窗口的尺寸和最大化状态，保留原有 `xorg.conf` 与 Intel + NVIDIA PRIME 配置。
- **Ubuntu 无头主机基础配置**（`scripts/headless-ubuntu-setup.sh`）：启用 `ssh.service`、屏蔽系统自动休眠（`sleep/suspend/hibernate`），并将 GDM 登录界面固定为 X11（`WaylandEnable=false`）以便无显示器重启后通过 RustDesk 远程登录。
- **WSL2 Mirrored 入站防火墙脚本**（`scripts/wsl-mirrored-ssh-firewall.ps1`）：在 Windows Hyper-V 防火墙放行或移除指定 SSH 端口，支持局域网 SSH 直连 WSL2。
- **RustDesk 自建中继模板**（`docker/rustdesk-server/docker-compose.yml`）：带 `-k _` 强制密钥校验的 `hbbs` + `hbbr` Docker Compose 配置。
- **专项配置指南**（`docs/`）：双机 Clash TUN 与 WSL2 `mirrored` 共存（含 MTU `1500` 修复）、RustDesk 局域网直连、高分屏清晰度调优、隐私模式，以及有线上网 + Wi-Fi 专用局域网双网卡分流。

## 仓库结构

```text
.
├── scripts/
│   ├── vscreen                       # GNOME X11 虚拟屏开关与窗口迁移（自动适配分辨率）
│   ├── virtual-display.sh            # 通用 X11 纯软件虚拟显示器管理（热开关 + GRUB 参数生成）
│   ├── headless-ubuntu-setup.sh      # Ubuntu 无头主机配置（SSH / 防休眠 / GDM X11）
│   └── wsl-mirrored-ssh-firewall.ps1 # Windows WSL2 mirrored 模式 Hyper-V 防火墙 SSH 放行
├── docker/
│   └── rustdesk-server/
│       ├── docker-compose.yml        # RustDesk 自建 ID/中继服务端（hbbs + hbbr）
│       └── .env.example              # 中继服务器公网地址示例
└── docs/
    ├── wsl2-clash-tun.md             # WSL2 mirrored + 双机 Clash TUN（MTU 1500）完整配置
    ├── rustdesk-selfhost.md          # RustDesk 局域网直连、I444/高分屏调优与自建中继
    └── dual-nic-lan-split.md         # 双网卡分流：有线上网 + Wi-Fi 专用局域网远控
```

## 快速开始

### 1. 在 Ubuntu X11 主机上开关虚拟显示器（含窗口自动迁移）

环境要求：Ubuntu 桌面版（GNOME X11 会话）、`x11-xserver-utils`（`xrandr` / `cvt`）、`xdotool`、`python3-gi`、带空闲 DRM 输出口的显卡（如 Intel `i915` 核显 `HDMI-A-1`）。

软链接 `vscreen` 到用户命令目录：

```bash
ln -sfn "$(pwd)/scripts/vscreen" ~/.local/bin/vscreen
```

常用命令：

```bash
vscreen status           # 查看实体屏、虚拟屏、主屏与窗口位置
vscreen on               # 有实体屏时启用 2560x1600 主屏；无实体屏时启用 1920x990 主屏，并迁移所有窗口
vscreen on 1920x1080     # 手动指定虚拟屏分辨率
vscreen off              # 关闭虚拟屏，切回实体主屏并将所有窗口调整尺寸迁回实体屏
vscreen toggle           # 在开启与关闭虚拟屏之间切换
vscreen headless         # 强制按无实体屏默认分辨率（1920x990@100%）应用
```

生成无显示器开机自启所需的 GRUB 内核参数：

```bash
./scripts/virtual-display.sh grub-line --connector card1-HDMI-A-1 --width 1920 --height 990 --rate 60
```

将输出的 `video=HDMI-A-1:1920x990MR@60e` 添加到 `/etc/default/grub` 的 `GRUB_CMDLINE_LINUX_DEFAULT` 后执行 `sudo update-grub` 并重启。

### 2. 配置 Ubuntu 无头运行（SSH + 防休眠 + GDM X11）

先用 `--dry-run` 预览将执行的操作：

```bash
./scripts/headless-ubuntu-setup.sh --all --dry-run
```

确认后执行：

```bash
sudo ./scripts/headless-ubuntu-setup.sh --all
```

支持按需单独执行 `--enable-ssh`、`--mask-sleep`、`--unmask-sleep`、`--gdm-x11`。

### 3. Windows WSL2（Mirrored 模式）放行局域网 SSH

环境要求：Windows 11（WSL 2.0+ 且 `.wslconfig` 已启用 `networkingMode=mirrored`）、管理员 PowerShell。

在管理员 PowerShell 中运行：

```powershell
.\scripts\wsl-mirrored-ssh-firewall.ps1 -Port 2222
```

如需撤销该规则：

```powershell
.\scripts\wsl-mirrored-ssh-firewall.ps1 -Port 2222 -Remove
```

若 Windows 宿主机同时开启 **Clash Verge Rev TUN 模式** 后 WSL2 出现 HTTPS 超时，请在 Clash Verge Rev 的 TUN 设置中手动输入并保存 MTU 为 `1500` 后重启 TUN；详细排查与验证步骤见 [docs/wsl2-clash-tun.md](docs/wsl2-clash-tun.md)。

### 4. 部署 RustDesk 自建中继（可选，用于跨公网连接）

```bash
cd docker/rustdesk-server
cp .env.example .env
# 将 .env 中的 RUSTDESK_RELAY_HOST 修改为服务器公网 IP 或域名
docker compose up -d
cat ./data/id_ed25519.pub
```

客户端配置、局域网直连（TCP `21118`）、跨分辨率 `I444` 清晰度调优与隐私模式见 [docs/rustdesk-selfhost.md](docs/rustdesk-selfhost.md)。

### 5. 双网卡分流（有线上网 + Wi-Fi 专用局域网远控）

将主机上用于局域网远控的 Wi-Fi 连接设为不接管默认网关与 DNS：

```bash
nmcli connection modify "<WIFI_CONN>" ipv4.never-default yes ipv4.ignore-auto-dns yes ipv6.never-default yes ipv6.ignore-auto-dns yes
nmcli connection up "<WIFI_CONN>"
```

验证与恢复方式见 [docs/dual-nic-lan-split.md](docs/dual-nic-lan-split.md)。

## 适用边界与限制

- `scripts/vscreen` 与 `scripts/virtual-display.sh` 适用于 Linux X11 + DRM/KMS 驱动（优先使用空闲 HDMI 接口，避免 DisplayPort 链路训练失败）；纯 Wayland 会话不适用 `xrandr` 热添加模式与 X11 窗口迁移。
- 通过 `echo on > /sys/class/drm/.../status` 启用的虚拟屏重启后失效，长期无显示器运行需配合 `grub-line` 输出的内核参数并执行 `sudo update-grub`。
- `scripts/headless-ubuntu-setup.sh --gdm-x11` 修改 `/etc/gdm3/custom.conf`（自动保留时间戳备份），需重启 `gdm3` 或重启系统后生效。
- `scripts/wsl-mirrored-ssh-firewall.ps1` 仅作用于 WSL2 `mirrored` 网络模式对应的 Hyper-V 防火墙；传统 NAT 模式需另行配置 `netsh interface portproxy`。
