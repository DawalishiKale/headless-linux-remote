# KDE Plasma（X11）原生 150% 缩放迁移与远程适配指南

当控制端为 `2560×1600 @ 150%` 等高分屏笔记本、被控端为无头 Ubuntu X11 工作站时，GNOME X11 无法提供清晰且应用兼容的 150% 分数缩放：

- 开启实验性 `x11-randr-fractional-scaling` 会扩大 X11 帧缓冲后再缩放，导致 RustDesk 捕获画面发糊或视口溢出。
- 仅调大 `text-scaling-factor`（字体缩放）会让部分 Electron / Qt / 跨平台桌面软件（如微信等）出现字号与控件比例错乱。

迁移到 **KDE Plasma 5（X11）+ SDDM** 可在 X11 下原生启用 150% DPI 缩放，配合 NVIDIA `CustomEDID`（`2560×1486` / `2560×1600`）与 RustDesk **原始尺寸** 实现 1:1 像素对齐。`scripts/vscreen` 已支持自动检测 Mutter（GNOME）与 `xrandr`（KDE / 通用 X11）后端。

## 1. 安装 KDE Plasma（X11）与 SDDM

在 Ubuntu 24.04 上安装精简版 KDE 桌面、网络管理、输入法模块、截图工具与 SDDM 登录钱包自动解锁模块：

```bash
sudo apt update
sudo apt install -y \
  kde-plasma-desktop \
  plasma-nm \
  kde-config-fcitx5 \
  kde-spectacle \
  gwenview \
  ark \
  libpam-kwallet5
```

安装过程中若弹出默认显示管理器选择界面，选择 **`sddm`**；若未弹出，安装后执行：

```bash
sudo dpkg-reconfigure sddm
```

将 SDDM 固定为 X11 会话（确保 NVIDIA `CustomEDID` 与 RustDesk X11 捕获稳定工作）：

```bash
sudo mkdir -p /etc/sddm.conf.d
sudo tee /etc/sddm.conf.d/10-x11.conf >/dev/null <<'EOF'
[General]
DisplayServer=x11
EOF
```

验证默认显示管理器已切换为 SDDM，然后重启系统并在登录界面选择 **`Plasma (X11)`**：

```bash
cat /etc/X11/default-display-manager
# 应输出 /usr/bin/sddm
sudo reboot
```

> **重要**：远程操作迁移桌面时，**务必先切换到 SDDM 并重启进入 KDE Plasma（X11）后，再卸载 GNOME / GDM3**。如果在 GDM3 运行期间直接 `apt purge gdm3 gnome-shell`，`gdm3.prerm` 会在卸载中途停止当前图形会话，导致远程断连和包状态残缺。

## 2. 配置 150% 缩放与基础体验

进入 KDE Plasma（X11）后，通过 `kwriteconfig5` 写入全局 150% 缩放（`144 DPI`）与光标大小，注销或重启后全部应用生效：

```bash
# 150% 界面与屏幕缩放（将 DP-3 替换为 xrandr 中实际主输出名）
kwriteconfig5 --file kdeglobals --group KScreen --key ScaleFactor 1.5
kwriteconfig5 --file kdeglobals --group KScreen --key ScreenScaleFactors "DP-3=1.5;"

# 字体 DPI = 96 * 1.5 = 144，指针大小 36
kwriteconfig5 --file kcmfonts --group General --key forceFontDPI 144
kwriteconfig5 --file kcminputrc --group Mouse --key cursorSize 36

# 可选：将默认终端设为 Kitty
kwriteconfig5 --file kdeglobals --group General --key TerminalApplication kitty
kwriteconfig5 --file kdeglobals --group General --key TerminalService kitty.desktop

# 关闭 KDE 崩溃报告弹窗（切勿直接 apt purge drkonqi，见第 5 节）
kwriteconfig5 --file drkonqirc --group General --key Enabled false
```

## 3. 配置快捷键（`vscreen` 切换与 `Win + Shift + S` 截图）

在 KDE 中通过配置文件修改全局快捷键前，**必须先停止 `plasma-kglobalaccel.service`**，改完后再启动，否则正在运行的 `kglobalaccel` 会在退出或重载时覆盖 `~/.config/kglobalshortcutsrc`。

### 3.1 截图快捷键对齐 Windows（`Win + Shift + S`）

KDE Spectacle 默认将区域截图绑定在 `Meta + Shift + Print`。将其改为 `Meta + Shift + S` 并开启截图自动复制到剪贴板：

```bash
# 截图完成后自动将图片写入剪贴板
kwriteconfig5 --file spectaclerc --group General --key clipboardGroup PostScreenshotCopyImage

systemctl --user stop plasma-kglobalaccel.service
python3 - <<'PY'
from pathlib import Path
import re

p = Path.home() / ".config/kglobalshortcutsrc"
text = p.read_text(encoding="utf-8")
text = re.sub(
    r"^RectangularRegionScreenShot=.*$",
    "RectangularRegionScreenShot=Meta+Shift+S\\tMeta+Shift+Print,Meta+Shift+Print,Capture Rectangular Region",
    text,
    flags=re.M,
)
p.write_text(text, encoding="utf-8")
PY
systemctl --user start plasma-kglobalaccel.service
```

效果：
- 焦点在 **RustDesk 窗口内**按 `Win + Shift + S` → 呼出 Ubuntu Spectacle 区域截图，框选确认后自动进入剪贴板。
- 焦点在 **RustDesk 窗口外**按 `Win + Shift + S` → 呼出 Windows 自带截图工具。

### 3.2 绑定 `vscreen 1`~`4`（`Ctrl+Alt+1`~`4`）

为 4 档分辨率创建隐藏的 `.desktop` 入口，再在 KDE「系统设置 → 快捷键 → 添加应用程序」中绑定到 `Ctrl+Alt+1`~`Ctrl+Alt+4`（或写入 `~/.config/kglobalshortcutsrc`）：

```bash
mkdir -p ~/.local/share/applications
for i in 1 2 3 4; do
  cat > ~/.local/share/applications/vscreen-${i}.desktop <<EOF
[Desktop Entry]
Type=Application
Name=vscreen ${i}
Exec=${HOME}/.local/bin/vscreen ${i}
NoDisplay=true
EOF
done
```

验证 `vscreen` 在 KDE X11 下正常工作（`vscreen 1` / `2` 的 1920 档位自动应用 `100%` 缩放，`vscreen 3` / `4` 的 2560 档位自动应用 `150%` 缩放，跨缩放档切换时自动同步更新 `kdeglobals`、`kcmfonts`、`kcminputrc`、`xrdb`、`xsettingsd` 与 Plasma 面板）：

```bash
vscreen status
# 预期输出包含：DP-3 2560x1486@60Hz scale=150% PRIMARY
```

## 4. 清理 GNOME 与无用弹窗（安全操作流程）

确认已处于 `Plasma (X11)` 会话（`echo "$XDG_CURRENT_DESKTOP $DISPLAY"` 输出 `KDE :0`）后，**任何卸载前先用 `apt-get -s` 模拟检查依赖**，确认不会误删 `plasma-desktop`、`sddm`、`xorg` 或 NVIDIA 驱动再执行：

```bash
# 1. 先模拟检查将移除的包列表
apt-get -s purge \
  gdm3 gnome-shell gnome-shell-common gnome-session-bin gnome-session-common \
  ubuntu-session gnome-control-center nautilus eog evince \
  update-notifier update-manager ubuntu-release-upgrader-gtk \
  apport apport-gtk whoopsie kerneloops

# 2. 确认模拟输出中不包含 plasma-*、sddm、xorg、nvidia-* 后再正式执行
sudo apt purge -y \
  gdm3 gnome-shell gnome-shell-common gnome-session-bin gnome-session-common \
  ubuntu-session gnome-control-center nautilus eog evince \
  update-notifier update-manager ubuntu-release-upgrader-gtk \
  apport apport-gtk whoopsie kerneloops
sudo apt autoremove -y --purge
```

若同时卸载了 `plasma-discover` 等 KDE 软件，底部任务栏可能留下失效的空白文档图标（`org.kde.discover.desktop`），右键「取消固定」即可移除。

## 5. 常见问题与避坑记录

### 5.1 卸载陷阱：`drkonqi` 与 `update-notifier-common`

| 目标功能 | 错误做法 | 正确做法 |
| --- | --- | --- |
| 关闭 KDE 崩溃弹窗 | `apt purge drkonqi`（会连带卸载 `plasma-desktop` 与 `plasma-workspace`） | 保留软件包，执行 `kwriteconfig5 --file drkonqirc --group General --key Enabled false` |
| 关闭 Ubuntu 更新提示 | `apt purge update-notifier-common`（会连带卸载 `xserver-xorg` / `xorg`） | 仅卸载 `update-notifier`、`update-manager`、`ubuntu-release-upgrader-gtk` |

### 5.2 Chrome 弹出 KDE 钱包（KWallet）解锁框

Chrome 在 KDE 下使用 KWallet 加密保存登录态。安装 `libpam-kwallet5` 后，SDDM 登录时会自动以用户登录密码解锁默认钱包，无需禁用钱包服务。

### 5.3 X11 截图退出后剪贴板变空 / 终端工具无法读取剪贴板图片

X11 的剪贴板数据由**复制它的应用程序进程持有**，并非由 X Server 持久化。Spectacle 截图完成并退出后，如果没有剪贴板管理器接手保存图片，X11 剪贴板会立刻清空，导致依赖 `xclip -selection clipboard -o -target TARGETS` 的 CLI 工具报错（`target TARGETS not available` / 无法读取剪贴板）。

在 `~/.config/klipperrc` 中保持 Klipper 开启图片托底，同时关闭鼠标划选同步（避免终端划选覆盖 `Ctrl+C`）：

```bash
kwriteconfig5 --file klipperrc --group General --key PreventEmptyClipboard true
kwriteconfig5 --file klipperrc --group General --key NoEmptyClipboard true
kwriteconfig5 --file klipperrc --group General --key IgnoreImages false
kwriteconfig5 --file klipperrc --group General --key KeepClipboardContents true
kwriteconfig5 --file klipperrc --group General --key IgnoreSelection true
kwriteconfig5 --file klipperrc --group General --key SyncClipboards false
systemctl --user restart plasma-plasmashell.service
```

> 若通过脚本修改 `~/.config/plasma-org.kde.plasma.desktop-appletsrc`（如清理任务栏图标），需先 `systemctl --user stop plasma-plasmashell.service`，编辑后再启动，避免退出中的 `plasmashell` 用内存旧配置覆盖文件。

### 5.4 重启后首次连入 RustDesk 退回软件 AV1 或剪贴板未就绪

桌面刚登录完成时，RustDesk 会在后台异步探测 NVIDIA 硬编码能力（`h264_nvenc` / `hevc_nvenc`）。若在登录后的 1 秒内抢先建立远程会话，该次连接可能先回退到软件 `AV1` 编码或剪贴板监听未完全就绪。

解决方法：在控制端**断开并重新连接一次**，服务端日志 `~/.local/share/logs/RustDesk/server/rustdesk_rCURRENT.log` 中即可确认切回 `hevc_nvenc` 且双向剪贴板恢复正常。
