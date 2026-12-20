# NVIDIA 单屏持久化无头方案（ConnectedMonitor + 4 档 CustomEDID）

在配备 NVIDIA 独显的 Ubuntu X11 工作站上，通过 Xorg `OutputClass` 配合 `ConnectedMonitor` 与自定义 4 档 `CustomEDID`，在无物理显示器接入时即可通过纯软件配置保持单屏主显示输出，并随时热切换 4 档分辨率。

## 适用场景

- 远程控制（RustDesk）与本地插 1080p 实体显示器交替使用，拔掉显示器后需要保持 Xorg 桌面和远程画面不中断。
- 物理转接器（如 `DP -> HDMI -> VGA`）偶尔丢失 EDID 导致分辨率跌落，需要用静态 EDID 锁死可用模式。
- 控制端同时存在 1080p 外接屏和 `2560×1600` 高分笔记本屏，需要一键切换精确匹配的分辨率，并自动整理窗口位置与最大化状态。

## 1. 确认 NVIDIA 输出口编号（`DFP-X`）

先查看 Xorg 日志里当前使用的 NVIDIA 端口名称：

```bash
grep -iE "NVIDIA\(GPU-0\):.*DFP-" /var/log/Xorg.*.log ~/.local/share/xorg/Xorg.*.log 2>/dev/null | tail -n 20
```

记录目标接口名（下文以 `DFP-3` 为例，在 `xrandr` 中通常显示为 `DP-3`）。

## 2. 生成 4 档 EDID 二进制并安装到 `/etc/X11/`

使用仓库内置的 `scripts/generate-edid.py` 生成 128 字节 EDID（默认包含 4 档 60 Hz 模式，首选模式为 `1920×1080` 以兼容普通实体屏）：

| 档位 | 分辨率 | 典型用途 |
| --- | --- | --- |
| `vscreen 1` | `1920×1080` | 本地 1080p 实体显示器（默认首选） |
| `vscreen 2` | `1920×990` | 1080p 控制端 RustDesk 窗口最大化 1:1 视口 |
| `vscreen 3` | `2560×1486` | `2560×1600 @ 150%` Win11 控制端 RustDesk 窗口最大化 1:1 视口 |
| `vscreen 4` | `2560×1600` | 原生 `2560×1600` 全屏或高分窗口 |

生成并复制：

```bash
python3 scripts/generate-edid.py -o /tmp/edid-4modes.bin
sudo cp /tmp/edid-4modes.bin /etc/X11/edid-4modes.bin
```

如需自定义其他 4 个分辨率，可通过 `--mode` 重复传入（最多 4 项）：

```bash
python3 scripts/generate-edid.py --mode 1920x1080 --mode 1920x990 --mode 2560x1440 --mode 2560x1600 -o /tmp/edid-4modes.bin
```

## 3. 写入 NVIDIA Xorg `OutputClass` 配置

创建 `/etc/X11/xorg.conf.d/20-nvidia-edid.conf`（按需将 `DFP-3` 替换为第 1 步查到的接口）：

```bash
sudo mkdir -p /etc/X11/xorg.conf.d
sudo tee /etc/X11/xorg.conf.d/20-nvidia-edid.conf >/dev/null <<'EOF'
Section "OutputClass"
    Identifier "nvidia-custom-edid"
    MatchDriver "nvidia-drm"
    Option "ConnectedMonitor" "DFP-3"
    Option "CustomEDID" "DFP-3:/etc/X11/edid-4modes.bin"
    Option "ModeValidation" "NoMaxPClkCheck, NoHorizSyncCheck, NoVertRefreshCheck"
EndSection
EOF
```

说明：
- `ConnectedMonitor` 使该端口在拔掉实体屏或无头开机时仍保持已连接状态。
- `CustomEDID` 提供静态 4 档模式，避免无头开机或劣质转接器丢失 EDID。
- `ModeValidation` 放开像素时钟校验，使 `2560×1486`、`2560×1600` 在高像素时钟下可正常暴露给 `xrandr` / Mutter。

若 `/etc/default/grub` 中配置过核显强制输出参数（如 `video=HDMI-A-1:...`），需移除并执行 `sudo update-grub`，防止双显卡同时输出引发桌面同步阻塞。

重启后验证：

```bash
xrandr --current
```

`DP-3` 下应原生列出全部 4 个模式（`1920x1080` 带 `+` 为首选）。

## 4. 使用 `vscreen` 与桌面快捷键切换档位

软链接 `vscreen`（自动识别 GNOME Mutter 与 KDE / 通用 X11 `xrandr` 后端）：

```bash
mkdir -p ~/.local/bin
ln -sfn "$(pwd)/scripts/vscreen" ~/.local/bin/vscreen
```

命令行切换：

```bash
vscreen 1    # 1920x1080
vscreen 2    # 1920x990
vscreen 3    # 2560x1486
vscreen 4    # 2560x1600
vscreen status
```

在 GNOME 中可将 `vscreen 1`~`4` 绑定到 `Ctrl+Alt+1`~`Ctrl+Alt+4`（设置 → 键盘 → 自定义快捷键，命令填 `/home/<USER>/.local/bin/vscreen 1` 等）；KDE Plasma（X11）下的 150% 原生缩放与快捷键配置见 [docs/kde-x11-150-scaling.md](kde-x11-150-scaling.md)。

## 5. 与实体显示器混用时的注意事项

- 当 `DP-3` 切到 `2560×1486` 或 `2560×1600` 且 **1080p 实体屏仍插在该接口上** 时，实体屏会因超出物理上限而显示「输入信号超出范围」，远程画面不受影响。
- 拔掉实体屏后远程画面保持在线；重新插回 1080p 实体屏前（或插回后遇到超范围提示时），按 **`Ctrl+Alt+1`** 或执行 `vscreen 1` 切回 `1920×1080` 即可点亮实体屏。
- 在 GNOME X11 下切勿同时启用 `x11-randr-fractional-scaling`，该选项会放大 X11 帧缓冲尺寸并导致 RustDesk 画面溢出或模糊；若需要原生 150% 缩放，请参考 [docs/kde-x11-150-scaling.md](kde-x11-150-scaling.md) 迁移至 KDE Plasma（X11）。

## 6. 已知缺陷与应急回滚（必读）

> 完整事故复盘见 [docs/incident-2026-12-20-postmortem.md](incident-2026-12-20-postmortem.md)（关联 Issue #1、#2、#3）。

- **`ConnectedMonitor` 会排他性屏蔽其余全部接口**：NVIDIA 驱动将同一物理 DP++ 口分为偶数（`DFP-0/2/4/6`，原生 DisplayPort）与奇数（`DFP-1/3/5/7`，TMDS/HDMI）通道。写死 `ConnectedMonitor "DFP-3"` 会屏蔽所有原生 DP 通道及未列出的其他端口，更换线材（如从 DP 转 HDMI 换为原生 DP）或接入主板核显口时会导致黑屏。生产环境更推荐直接使用 **硬件 DP 虚拟显示器欺骗器（EDID 插头）**。
- **实体屏黑屏时的 TTY 紧急回滚**：按 `Ctrl+Alt+F3` 切入字符终端，移走无头配置并重启显示管理器：
  ```bash
  sudo mv /etc/X11/xorg.conf.d/20-nvidia-edid.conf /etc/X11/20-nvidia-edid.conf.bak
  sudo systemctl restart sddm   # GNOME 环境替换为 gdm3
  ```
- **Turing 架构独显无头稳定性配置（防 `Xid 79` 掉卡）**：
  - 双显卡（核显 + 独显）台式工作站易被驱动默认开启笔记本专用的 **RTD3 动态断电（`DynamicPowerManagement=3`）**，当退出 RustDesk 显存跌破 200 MiB 时显卡进入深度休眠，后续被 RustDesk 每小时 `check-hwcodec-config` 唤醒时易在 `nvidia-open`（GSP）下触发 `Xid 79` 掉卡。
  - RTX 20 系列 / Quadro RTX x000 建议安装**闭源专有版驱动**（避免 `-open`），并运行仓库内置的一键稳定脚本：
    ```bash
    ./scripts/nvidia-workstation-fix.sh --status
    sudo ./scripts/nvidia-workstation-fix.sh --apply --dry-run
    sudo ./scripts/nvidia-workstation-fix.sh --apply
    ```
    脚本会自动关闭 RTD3（`NVreg_DynamicPowerManagement=0x00`）与 GSP（`NVreg_EnableGpuFirmware=0`）、黑名单 Turing VirtualLink 超时模块（`i2c_nvidia_gpu`/`ucsi_ccg`）、启用 `nvidia-persistenced --persistence-mode` 并向 GRUB 追加 `pcie_aspm=off`。
