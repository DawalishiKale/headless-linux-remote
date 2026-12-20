# headless-linux-remote

面向无显示器 Ubuntu X11 工作站与 Windows WSL2 笔记本的远程访问工具集与配置手册，覆盖 NVIDIA `CustomEDID` 持久化无头显示、4 档分辨率热切换与窗口适配、KDE Plasma（X11）原生 150% 缩放迁移、无头防休眠、RustDesk（含 [KomeijiReimu/rustdesk](https://github.com/KomeijiReimu/rustdesk) 的 `LAN/WebRTC` 局域网直连与自建中继），以及双机 Clash TUN 下的 WSL2 互通与双网卡分流。

## 核心能力

- **NVIDIA 单屏持久化无头与 4 档分辨率切换**（`scripts/generate-edid.py`、`scripts/vscreen`、`docs/nvidia-headless-edid.md`）：生成 128 字节 4 档 `CustomEDID`（`1920×1080`、`1920×990`、`2560×1486`、`2560×1600`），配合 Xorg `ConnectedMonitor` 在拔掉实体屏或无头开机时维持显示输出；`vscreen 1`~`4` 自动识别 GNOME（Mutter）与 KDE / 通用 X11（`xrandr`）后端，一键切换分辨率并重新适配所有可见窗口。
- **KDE Plasma（X11）原生 150% 缩放迁移与适配**（`docs/kde-x11-150-scaling.md`）：解决 GNOME X11 缺少原生 150% 分数缩放（导致画面发糊或部分桌面软件比例错乱）的问题，提供远程环境下从 GDM3/GNOME 安全迁至 SDDM + KDE Plasma（X11）的完整步骤，涵盖 `Win+Shift+S` 截图对齐、Klipper 剪贴板图片持久化与安全精简避坑。
- **核显 DRM 虚拟显示器**（`scripts/virtual-display.sh`、`scripts/vscreen`）：通过 Linux DRM/KMS 激活空闲显示接口并生成 GRUB 开机参数，适用于带空闲核显接口（如 `HDMI-A-1`）的 X11 主机。
- **Ubuntu 无头主机基础配置与 NVIDIA 稳定加固**（`scripts/headless-ubuntu-setup.sh`、`scripts/nvidia-workstation-fix.sh`）：启用并可选仅密钥加固 `ssh.service`（`--harden-ssh`）、屏蔽系统自动休眠、固定 GDM 为 X11；针对核显+独显台式工作站一键关闭 NVIDIA RTD3 动态断电与 Turing GSP 固件、启用 `nvidia-persistenced` 持久化模式与 `pcie_aspm=off`，防止无头待机唤醒触发 `Xid 79` 掉卡。
- **RustDesk 自建中继与 LAN/WebRTC 局域网直连**（`docs/rustdesk-lan-webrtc.md`、`docs/rustdesk-selfhost.md`、`docker/rustdesk-server/`）：覆盖原生 `hbbs`/`hbbr` `1.1.16` + `rd-lan-policy`（`TCP 21121`）授权部署（同 ID 局域网自动切换点对点 WebRTC、跨公网自动走中继）、多网卡与 Docker 网桥 `MASQUERADE` 冲突修复、1:1 最大化视口与 `H265` 60 FPS 硬编调优，以及可选 Docker Compose 中继模板。
- **WSL2 Mirrored 防火墙与双机 Clash TUN 互通**（`scripts/wsl-mirrored-ssh-firewall.ps1`、`docs/wsl2-clash-tun.md`）：放行 Windows Hyper-V 防火墙 SSH 入站端口，解决开启 Clash Verge Rev TUN 后的 MTU `1500` 超时问题。
- **双网卡局域网分流**（`docs/dual-nic-lan-split.md`）：通过 NetworkManager 将远控专用 Wi-Fi 设为纯局域网通道，保持有线网卡作为唯一默认外网出口。

## 仓库结构

```text
.
├── scripts/
│   ├── generate-edid.py              # 生成 128 字节 4 档 EDID 二进制（用于 NVIDIA CustomEDID）
│   ├── vscreen                       # X11 4 档分辨率切换与窗口自动适配（支持 GNOME Mutter 与 KDE/xrandr）
│   ├── virtual-display.sh            # 通用 X11 DRM 虚拟显示器热开关与 GRUB 参数生成
│   ├── headless-ubuntu-setup.sh      # Ubuntu 无头配置（SSH 启用与仅密钥加固 / 防休眠 / GDM X11）
│   ├── nvidia-workstation-fix.sh     # NVIDIA 台式工作站防 Xid 79 掉卡加固（关 RTD3/GSP/VirtualLink + 持久化模式 + pcie_aspm=off）
│   └── wsl-mirrored-ssh-firewall.ps1 # Windows WSL2 mirrored 模式 Hyper-V 防火墙 SSH 放行
├── docker/
│   └── rustdesk-server/
│       ├── docker-compose.yml        # RustDesk 自建 ID/中继服务端（hbbs + hbbr）
│       └── .env.example              # 中继服务器公网地址示例
└── docs/
    ├── nvidia-headless-edid.md       # NVIDIA ConnectedMonitor + 4 档 CustomEDID 无头完整流程
    ├── incident-2026-12-20-postmortem.md # 事故复盘：NVIDIA Xid 79 掉卡、CustomEDID 黑屏与 vscreen/SSH 缺陷总结
    ├── kde-x11-150-scaling.md        # KDE Plasma（X11）原生 150% 缩放迁移、快捷键与剪贴板/卸载避坑
    ├── rustdesk-lan-webrtc.md        # 自建 hbbs/hbbr 1.1.16 + rd-lan-policy 实现 LAN/WebRTC 直连与多网卡/Docker 修复
    ├── rustdesk-selfhost.md          # RustDesk 局域网 IP 直连、1:1 视口调优与 Docker 中继模板
    ├── wsl2-clash-tun.md             # WSL2 mirrored + 双机 Clash TUN（MTU 1500）配置
    └── dual-nic-lan-split.md         # 双网卡分流：有线上网 + Wi-Fi 专用局域网远控
```

## 快速开始

### 1. 配置 Ubuntu 无头运行（SSH + 防休眠 + GDM X11）

环境要求：Ubuntu 桌面版（GNOME X11）。先预览将执行的操作，确认后再应用：

```bash
./scripts/headless-ubuntu-setup.sh --all --dry-run
sudo ./scripts/headless-ubuntu-setup.sh --all
```

支持按需单独执行 `--enable-ssh`、`--harden-ssh`（写入仅密钥认证配置并检查 `authorized_keys`）、`--mask-sleep`、`--unmask-sleep`、`--gdm-x11`。

若主机配备 NVIDIA 独显（尤其是 Turing 架构如 RTX 20 / Quadro RTX x000），建议同时检查并应用工作站稳定性配置以防止无头待机唤醒触发 `Xid 79` 掉卡：

```bash
./scripts/nvidia-workstation-fix.sh --status
sudo ./scripts/nvidia-workstation-fix.sh --apply --dry-run
sudo ./scripts/nvidia-workstation-fix.sh --apply
```

### 2. 配置 NVIDIA 持久化无头显示与 4 档分辨率切换

依赖：`python3`、`x11-xserver-utils`、`xdotool`（GNOME Mutter 后端额外需要 `python3-gi`）。

生成默认 4 档 EDID（`1920×1080`、`1920×990`、`2560×1486`、`2560×1600`）并安装到 `/etc/X11/`：

```bash
python3 scripts/generate-edid.py -o /tmp/edid-4modes.bin
sudo cp /tmp/edid-4modes.bin /etc/X11/edid-4modes.bin
```

写入 `/etc/X11/xorg.conf.d/20-nvidia-edid.conf`（将 `DFP-3` 替换为本机 Xorg 日志中对应的 NVIDIA 端口名）后重启：

```text
Section "OutputClass"
    Identifier "nvidia-custom-edid"
    MatchDriver "nvidia-drm"
    Option "ConnectedMonitor" "DFP-3"
    Option "CustomEDID" "DFP-3:/etc/X11/edid-4modes.bin"
    Option "ModeValidation" "NoMaxPClkCheck, NoHorizSyncCheck, NoVertRefreshCheck"
EndSection
```

软链接 `vscreen` 并按需切换分辨率（可在桌面快捷键设置中将 `vscreen 1`~`4` 绑定到 `Ctrl+Alt+1`~`Ctrl+Alt+4`）：

```bash
mkdir -p ~/.local/bin
ln -sfn "$(pwd)/scripts/vscreen" ~/.local/bin/vscreen

vscreen status    # 查看当前显示器与窗口几何信息
vscreen 1         # 1920x1080（本地 1080p 实体屏，KDE 下自动 100% 缩放）
vscreen 2         # 1920x990（1080p 控制端最大化视口，KDE 下自动 100% 缩放）
vscreen 3         # 2560x1486（2560x1600@150% Win11 控制端最大化视口，KDE 下自动 150% 缩放）
vscreen 4         # 2560x1600（KDE 下自动 150% 缩放）
```

完整端口识别与排障见 [docs/nvidia-headless-edid.md](docs/nvidia-headless-edid.md)。若控制端为 `2560×1600 @ 150%` 高分屏且需要被控端原生 150% 清晰缩放，可按 [docs/kde-x11-150-scaling.md](docs/kde-x11-150-scaling.md) 迁移至 KDE Plasma（X11）。若主机使用核显空闲 DRM 接口，可使用 `./scripts/virtual-display.sh` 或 `vscreen on` / `off` / `solo`。

### 3. 配置 RustDesk（[KomeijiReimu/rustdesk](https://github.com/KomeijiReimu/rustdesk) + `LAN/WebRTC`）

1. 在控制端与被控端安装 [KomeijiReimu/rustdesk](https://github.com/KomeijiReimu/rustdesk) `1.5.5-5` 或更高版本。
2. 在云服务器部署原生 `hbbs`/`hbbr` `1.1.16` 与 `rd-lan-policy`（`TCP 21121`），放行安全组 `TCP 21115-21117,21121` 与 `UDP 21116`，完整步骤见 [docs/rustdesk-lan-webrtc.md](docs/rustdesk-lan-webrtc.md)。
3. 在 Ubuntu 被控端设置自建服务器、固定密码与简体中文（`~/.config/rustdesk/RustDesk_local.toml` 的 `[options]` 下添加 `lang = 'cn'`）：
   ```bash
   sudo rustdesk --option custom-rendezvous-server <SERVER_IP>
   sudo rustdesk --option relay-server <SERVER_IP>
   sudo rustdesk --option key '<HBBS_PUBKEY>'
   sudo rustdesk --password '<YOUR_PASSWORD>'
   sudo rustdesk --option verification-method use-permanent-password
   sudo systemctl restart rustdesk
   ```
4. 控制端填入同一 ID/中继服务器与 Key（API 服务器留空，取消勾选 WebSocket），通过被控端设备 ID 连接；连接后在顶部显示器菜单选择 **原始尺寸**、自定义帧率 **60**，并按需选择 **`H265`**（NVIDIA 硬编稳 60 FPS）或 **`VP9 + 4:4:4`**，配合 `vscreen 2` / `vscreen 3` 实现 1:1 像素对齐。

多网卡 / Docker 网桥导致的 `LAN/WebRTC` 回退修复见 [docs/rustdesk-lan-webrtc.md](docs/rustdesk-lan-webrtc.md)；局域网 IP 直连与 Docker 中继部署见 [docs/rustdesk-selfhost.md](docs/rustdesk-selfhost.md)。

### 4. Windows WSL2（Mirrored 模式）SSH 放行与 Clash TUN

环境要求：Windows 11（WSL 2.0+，`.wslconfig` 已设 `networkingMode=mirrored`）、管理员 PowerShell。

```powershell
.\scripts\wsl-mirrored-ssh-firewall.ps1 -Port 2222
# 撤销规则：
.\scripts\wsl-mirrored-ssh-firewall.ps1 -Port 2222 -Remove
```

Windows 宿主机开启 Clash Verge Rev TUN 模式后若 WSL2 访问 HTTPS 超时，在 Clash Verge Rev TUN 设置中手动填写并保存 MTU 为 `1500` 后重启 TUN；详细验证见 [docs/wsl2-clash-tun.md](docs/wsl2-clash-tun.md)。

### 5. 双网卡局域网分流

将远控专用 Wi-Fi 设为仅用于本网段通信，由有线网卡承担默认出口与 DNS：

```bash
nmcli connection modify "<WIFI_CONN>" ipv4.never-default yes ipv4.ignore-auto-dns yes ipv6.never-default yes ipv6.ignore-auto-dns yes
nmcli connection up "<WIFI_CONN>"
```

验证与恢复命令见 [docs/dual-nic-lan-split.md](docs/dual-nic-lan-split.md)。

## 适用边界与限制

- `scripts/vscreen` 与 `scripts/virtual-display.sh` 适用于 Linux X11 会话；纯 Wayland 会话无法使用 `xrandr` 模式切换与 X11 窗口迁移。
- 使用 NVIDIA `CustomEDID` 输出 `2560×1486` 或 `2560×1600` 时，若该接口仍插着 1080p 实体屏，实体屏会提示信号超出范围；重新插回或使用 1080p 实体屏时执行 `vscreen 1`（或按 `Ctrl+Alt+1`）切回 `1920×1080`。
- `ConnectedMonitor` 具有排他性，会屏蔽其他未列出接口及原生 DP/TMDS 异构通道，Turing 架构独显在 `nvidia-open`（GSP）下亦存在 `Xid 79` 掉卡隐患；已知缺陷、应急回滚与硬件欺骗器替代方案详见 [docs/incident-2026-12-20-postmortem.md](docs/incident-2026-12-20-postmortem.md) 与 Issues #1–#4。
- GNOME X11 下启用 `x11-randr-fractional-scaling` 会扩大帧缓冲尺寸，导致 RustDesk 捕获画面溢出或模糊；GNOME 下保持 100% 整数缩放，需 150% 原生缩放请改用 KDE Plasma（X11）（见 [docs/kde-x11-150-scaling.md](docs/kde-x11-150-scaling.md)）。
- `scripts/headless-ubuntu-setup.sh --gdm-x11` 修改 `/etc/gdm3/custom.conf`（自动保留时间戳备份），需重启 `gdm3` 或系统生效。
- `scripts/wsl-mirrored-ssh-firewall.ps1` 仅作用于 WSL2 `mirrored` 模式对应的 Hyper-V 防火墙；传统 NAT 模式需另行配置 `netsh interface portproxy`。
