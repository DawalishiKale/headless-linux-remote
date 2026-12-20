# 生产事故复盘：NVIDIA `Xid 79` 掉卡、无头 `CustomEDID` 黑屏与 `vscreen` 缺陷总结

**事件日期**：2026-12-19 至 2026-12-20（北京时间 UTC+8）  
**测试环境**：Dell Precision 3640 Tower（Intel UHD 630 核显 + NVIDIA Quadro RTX 5000 Turing 架构）、Ubuntu 24.04.5 LTS、Linux `7.0.0-38-generic`、SDDM + KDE Plasma（X11）、`nvidia-driver-595-open`（`595.99.02`）、RustDesk（`KomeijiReimu/rustdesk`）  
**关联 Issue**：本仓库 [#1](https://github.com/DawalishiKale/headless-linux-remote/issues/1)、[#2](https://github.com/DawalishiKale/headless-linux-remote/issues/2)、[#3](https://github.com/DawalishiKale/headless-linux-remote/issues/3)、[#4](https://github.com/DawalishiKale/headless-linux-remote/issues/4)；上游 RustDesk Fork [KomeijiReimu/rustdesk#1](https://github.com/KomeijiReimu/rustdesk/issues/1)、[#2](https://github.com/KomeijiReimu/rustdesk/issues/2)、[#3](https://github.com/KomeijiReimu/rustdesk/issues/3)

---

## 一、故障全景与时间线（北京时间 UTC+8）

本次故障表现为无人值守的实验室无头工作站连续一天风扇满转、远程无法连接，现场接实体显示器排障时又连环遇到黑屏、`vscreen 1` 报错、BIOS `SATA Operation` 恢复 `RAID On` 等问题。日志与系统取证证实，这些现象由 **4 个独立隐患在一次掉卡与冷重启中连锁触发**：

| 时间（UTC+8） | 事件 | 直接后果 |
| --- | --- | --- |
| `12-19 22:35:56` | 用户关闭持续 4 小时的 WebRTC 远程会话（`peer connection state: closed`、`stop video service`） | 仅 **0.8 秒后**（`22:35:57`），`rustdesk --service` 立刻触发积压的 `> 3600s` 定时重启机制，并执行一轮 4 上下文 NVENC/CUDA 硬件探测 |
| `12-19 23:35:58` | 精准间隔 **60 分钟 + 1 秒**，空载满 3600 秒后 `rustdesk --service` 再次自动杀进程重启 `rustdesk --server` | 强行唤醒刚进入 `P8` 低功耗态的 RTX 5000，并连续创建/销毁 `h264_nvenc`、`hevc_nvenc`、`h264 CUDA`、`hevc CUDA` 4 个硬件上下文 |
| `12-19 23:36:39` | 内核触发 `NVRM: Xid (PCI:0000:01:00): 79, GPU has fallen off the bus` 及 `Xid 154`、`GspRmFree failed` | GPU 脱离 PCIe 总线；显卡风扇失去驱动温控通信并锁死 100% 满转；图形栈与 RustDesk 僵死 |
| `12-19 23:50 – 12-20 21:09` | `sysstat (sar)` 连续 21 小时记录 CPU 锁死在 `12.68% user + 6.46% system`（约 3 核满载） | `Xorg`、`nvidia-modeset` 与 `rustdesk` 持续死等失联 GPU（`rustdesk.service` 累计空耗 CPU `7h 57m`），远控彻底失联 |
| `12-20 21:09 – 21:16` | 现场强制断电重启 | 老化耗尽的主板 CR2032 纽扣电池无法维持 CMOS，BIOS 恢复出厂设置（`SATA Operation` 弹回 `RAID On`、主板 RTC 时钟清零） |
| `12-20 21:16 – 21:42` | 重启后尝试接入实体显示器与在 `tty3` 执行 `vscreen 1` | `20-nvidia-edid.conf` 的 `ConnectedMonitor "DFP-3"` 屏蔽了全部原生 DisplayPort 与其他接口导致黑屏；`vscreen 1` 在 `tty3` 因缺少 `XAUTHORITY` 与非活动 VT 权限直接报错 |
| `12-20 21:42 – 21:44` | 在 `tty3` 移走 `20-nvidia-edid.conf`、清理 `~/.local/share/kscreen` 并重启 `sddm` | Xorg 回退到 Intel 核显 `card1 (DP-1)` 点亮屏幕，系统恢复可用 |

---

## 二、核心问题逐项复盘

### 1. NVIDIA Turing 架构 + `nvidia-open`（GSP）触发 `Xid 79` 掉卡（Issue #3）

**关键内核日志**：
```text
NVRM: Xid (PCI:0000:01:00): 79, GPU has fallen off the bus.
NVRM: Xid (PCI:0000:01:00): 154, GPU recovery action changed from 0x0 (None) to 0x1 (GPU Reset Required)
NVRM: GPU0 rpcRmApiFree_GSP: GspRmFree failed: hClient=0xc1d00011; hObject=0x00015070; status=0x0000000f
```

**根因**：
- **驱动与电源管理层（核心根因）**：
  - **RTD3 动态断电误启用**：核显 + 独显双显卡台式机被驱动默认开启了笔记本专用的 **`DynamicPowerManagement: 3`**（`DynamicPowerManagementVideoMemoryThreshold: 200 MiB`，PCIe `power/control=auto`，空载降速至 `2.5 GT/s` Gen1）。远控期间 RustDesk 占用显存超过 200 MiB 使 GPU 保持唤醒；**退出远控释放显存跌破 200 MiB 后，驱动即试图把 RTX 5000 断电放进低功耗休眠**。
  - **Turing + `nvidia-open` 强制 GSP**：Quadro RTX 5000（Turing TU104）运行开源内核模块 `nvidia-driver-595-open`（`EnableGpuFirmware: 18`），从 RTD3/P8 休眠态被强行唤醒时极易触发 GSP 固件失联。
  - **持久化模式未生效与子设备干扰**：Ubuntu 默认的 `nvidia-persistenced.service` 传入了 `--no-persistence-mode`（`Persistence-M: Off`），加剧了状态反复重置；同时 Turing 显卡自带的 VirtualLink USB-C 控制器（`01:00.3`，`i2c_nvidia_gpu` / `ucsi_ccg`）反复报 I2C `-ETIMEDOUT`。
- **RustDesk 退出后立即重启 + 每小时自启触发链（`src/platform/linux.rs`）**：
  - RustDesk Linux 后台服务（`rustdesk --service`）内置了 `last_restart.elapsed().as_secs() > 3600` 的定时清理机制：空载时每 **60 分钟 + 1 秒**自动杀掉并通过 `sudo -u <user>` 重拉 `rustdesk --server`；若某次远程会话持续超过 1 小时，**一旦用户断开/退出远控，0.8 秒内会立刻触发积压的重启**。
  - 每次重启都会运行 `check-hwcodec-config`，在 GPU 上依次创建并销毁 **`h264_nvenc`、`hevc_nvenc`、`h264 CUDA`、`hevc CUDA`** 4 个硬件编解码上下文。本次正是用户退出会话（`22:35:56`）→ 0.8 秒后重启探测（`22:35:57`）→ 显存跌破 200 MiB 进入 RTD3 休眠 → 整 1 小时后空载再次唤醒探测（`23:35:58`）→ 41 秒后 GSP 固件挂死触发 `Xid 79`。
  - 伴随发现的 RustDesk 侧问题（已分别提交 [KomeijiReimu/rustdesk#1](https://github.com/KomeijiReimu/rustdesk/issues/1)–[#3](https://github.com/KomeijiReimu/rustdesk/issues/3)）：开源自建 `hbbs`/`hbbr` 下每 ~2 分钟向 `:21114/api/*` 发 POST 并触发 18s `:21116` TCP Proxy 超时刷屏；开启 Clash TUN 时 `local-ip-addr` 被写入 `198.18.0.0`；重启 `sddm` 时旧会话进程 `pkill` 权限不足残留。
- **叠加与失联放大**：此前主机经历过近 20 小时满载烤卡（227W / 83°C），且备用带外 FRP SSH 通道因远端 `EOF` 不可用，一次 `Xid 79` 即造成远程彻底失联。

**解决与预防**：
- 直接运行本仓库新增的稳定性配置脚本 `scripts/nvidia-workstation-fix.sh`（支持 `--status` / `--dry-run` / `--apply` / `--revert`，同时兼容 Ubuntu 与 Arch Linux）：
  ```bash
  ./scripts/nvidia-workstation-fix.sh --status
  sudo ./scripts/nvidia-workstation-fix.sh --apply --dry-run
  sudo ./scripts/nvidia-workstation-fix.sh --apply
  ```
- 该脚本会自动写入 `/etc/modprobe.d/nvidia-workstation-stable.conf`（`NVreg_EnableGpuFirmware=0`、`NVreg_DynamicPowerManagement=0x00`、黑名单 `i2c_nvidia_gpu` 与 `ucsi_ccg`），为 `nvidia-persistenced.service` 启用 `--persistence-mode` drop-in，并在 `/etc/default/grub` 中幂等追加 `pcie_aspm=off`。
- Turing 架构显卡同时切换回**闭源专有版驱动**（Ubuntu 执行 `sudo apt install -y nvidia-driver-595`；Arch 执行 `sudo pacman -S nvidia-dkms` 或 `nvidia-lts`）后重启；物理检修时顺手重插显卡金手指与 8-pin 供电线。

---

### 2. 持久化无头方案 `ConnectedMonitor "DFP-3"` 的排他性屏蔽缺陷（Issue #1）

按 `docs/nvidia-headless-edid.md` 写入 `/etc/X11/xorg.conf.d/20-nvidia-edid.conf`：
```text
Section "OutputClass"
    Identifier "nvidia-custom-edid"
    MatchDriver "nvidia-drm"
    Option "ConnectedMonitor" "DFP-3"
    Option "CustomEDID" "DFP-3:/etc/X11/edid-1080p.bin"
    Option "ModeValidation" "NoMaxPClkCheck, NoHorizSyncCheck, NoVertRefreshCheck"
EndSection
```

**暴露出的 3 个结构性缺陷**：
1. **偶数 DP 与奇数 TMDS 通道混淆 + 排他屏蔽**：
   NVIDIA 驱动将每个物理 DP++ 接口映射为偶数（`DFP-0/2/4/6`，原生 DisplayPort）与奇数（`DFP-1/3/5/7`，Internal TMDS / HDMI 被动转接）两个逻辑通道。`Xorg.0.log.old` 显示 `DFP-3` 是 `Internal TMDS`（165 MHz）。写死 `ConnectedMonitor "DFP-3"` 后，驱动强制忽略其余全部 8 个通道——开机 27 分钟内插入原生 DP 线或换插其他物理口，日志中**零热插拔事件**，显示器全程黑屏。
2. **双显卡（iGPU + dGPU）抢占输出**：
   当物理显示器改插到主板 Intel 核显口（`card1-DP-1`）时，由于 `20-nvidia-edid.conf` 仍把独显 `DFP-3` 伪装成在线主屏，Xorg 依然将桌面锁死在独显虚拟屏，主板核显口同样黑屏。
3. **缺少应急回退且绑定 Xorg**：
   现场排障只能切进 `tty3` 移走 `20-nvidia-edid.conf` 并重启显示管理器；此外该方案无法迁移到 Wayland。

**改进结论**：
- **首选方案改为硬件 DP 显卡欺骗器（EDID 诱骗插头）**：插在独显空闲接口即可实现原生持久无头，接入真显示器时即插即用，不篡改 Xorg 配置、不屏蔽任何物理口、同时兼容 X11 与 Wayland。
- 如仍需使用纯软件 `CustomEDID`，需在文档中补充 TTY 紧急回滚步骤与 `DFP` 奇偶通道说明。

---

### 3. `scripts/vscreen` 的 4 处代码缺陷（Issue #2）

1. **`tty3` / SSH 执行 `vscreen 1` 直接报错（`detect_env()` 缺少 `XAUTHORITY` 与 VT 校验）**：
   - `detect_env()` 仅探测 `DISPLAY`，未自动发现 SDDM/KDE 下的 `XAUTHORITY`（`/tmp/xauth_*`），在 `tty3` 下调用 `xrandr` 直接授权失败；
   - 未登录桌面时 `:0` 属于 `sddm` Greeter（`/run/sddm/xauth_*`），普通用户无权限操作；
   - 处于非活动 VT（如 `tty3`）时 Xorg 已释放 DRM Master，直接执行 `xrandr --mode` 会触发内核拒绝（`Configure crtc failed`），脚本缺少前置检测与友好提示。
2. **硬编码单卡接口名，不兼容 PRIME 双卡命名**：
   - 源码写死 `VIRTUAL_DRM_DEFAULT = "card1-HDMI-A-1"` 与 `VIRTUAL_OUT_CANDIDATES = ("DP-0", "HDMI-1")`；
   - 在 Intel `modesetting`（`card1`）+ `NVIDIA-G0`（`card2`）双卡下，独显接口名为 `DP-1-0` ~ `DP-1-7`（如本机为 `DP-1-3`），默认匹配失效。
3. **切换预设会暴力关闭所有副屏**：
   - `apply_xrandr_config()` 对不在 `entries` 中的所有已连接显示器追加 `--off`，执行 `vscreen 1~4` 会将双屏环境中的另一块正常实体屏直接关黑。
4. **`ensure_virtual_mode()` 报错文案误导且吞掉 `stderr`**：
   - XRandR 后端下 `xrandr --addmode` 失败时（常见于 NVIDIA 驱动拒绝非 EDID CVT 模式），错误提示仍硬编码为 `"did not appear ... in Mutter"`，且未透出 `xrandr` 原始报错。

---

### 4. 主板 CMOS 电池耗尽导致断电重置 BIOS

- **现象**：断电重启后 BIOS `SATA Operation` 从 `AHCI` 弹回 Dell 出厂默认 `RAID On`，同时 `systemd-timesyncd` 报错 `System clock time unset or jumped backwards`，主板硬件时钟（RTC）归零。
- **根因**：工作站服役 5–6 年，主板 **CR2032 纽扣电池**已耗尽；平时常年不断电靠主板待机供电维持配置而未暴露，本次因显卡掉卡被迫冷断电后一次性触发 CMOS 重置。
- **处理**：更换全新 CR2032 电池后进 BIOS 重新核对并保存：
  - `SATA Operation` → `AHCI`
  - `Virtualization Support (VT-x / VT-d)` → `Enabled`
  - `AC Recovery` → `Power On`（无人值守主机来电自启）

---

### 5. 无头主机 SSH 暴露面安全基线教训（Issue #4）

- `scripts/headless-ubuntu-setup.sh --enable-ssh` 仅启用了默认 `ssh.service`，未关闭密码认证、未限制监听网段或检查 `authorized_keys`。
- 在大二层/全校互通内网下，开放密码登录的 TCP 22 端口极易遭自动化弱口令字典爆破。
- **基线要求**：
  - 优先采用仅监听 `127.0.0.1` 的 FRP/WireGuard 隧道或配合 `ufw` 白名单；
  - 对外 SSH 必须强制关闭密码认证（`PasswordAuthentication no`、`KbdInteractiveAuthentication no`、`PermitRootLogin no`）；
  - Ubuntu 24.04 同时启用了 `ssh.socket` 与 `ssh.service`，停用对外 22 端口时必须两者一并 `disable --now`。

---

## 三、下一阶段整改清单

- [ ] **硬件层**：更换主板 CR2032 电池；重插显卡与 8-pin 供电线；采购并改用 **DP 硬件显卡欺骗器**替代 `ConnectedMonitor` 软件配置。
- [x] **驱动加固脚本**：已新增 `scripts/nvidia-workstation-fix.sh`（关闭 RTD3 `NVreg_DynamicPowerManagement=0x00`、关闭 GSP `NVreg_EnableGpuFirmware=0`、屏蔽 `i2c_nvidia_gpu`/`ucsi_ccg`、启用 `nvidia-persistenced --persistence-mode` 与 `pcie_aspm=off`）；主机端执行 `--apply` 并切回闭源 `nvidia-driver-595` 后重启生效。
- [x] **工具层（`scripts/vscreen`）**：已修复 Issue #2（补齐 `XAUTHORITY` 自动探测与 TTY 明确提示、兼容 PRIME `DP-1-*` 命名、默认保留副屏并新增 `--solo`、修正 `ensure_virtual_mode()` 报错文案并透出 stderr）。
- [x] **SSH 安全基线（`scripts/headless-ubuntu-setup.sh`）**：已修复 Issue #4（新增 `--harden-ssh` 仅密钥认证加固与 `authorized_keys` 防锁死检查）。
- [ ] **带外恢复与 RustDesk 配置**：修复远端 FRP SSH 隧道；在 Clash TUN 中绕过自建服务器与局域网段并清除 `RustDesk2.toml` 中的 `local-ip-addr = '198.18.0.0'`，重新轮换固定密码并关闭 `allow-remote-config-modification`。
