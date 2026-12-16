# RustDesk 局域网直连、高清调优与自建中继指南

客户端可使用官方版或社区定制分支（本项目验证环境使用 [KomeijiReimu/rustdesk](https://github.com/KomeijiReimu/rustdesk)）。

## 1. 局域网 IP 直连（不经过外部服务器）

1. 在**被控端**打开 RustDesk：
   - Windows 被控端应点击界面中的 **安装** 注册为系统服务（支持 UAC 管理员弹窗、锁屏界面连接与开机自启）。
   - 进入 **设置 → 安全 → 解锁安全设置**。
   - 设置固定访问密码。
   - 勾选 **允许 IP 直接访问**（默认 TCP 端口 `21118`）。
   - 勾选 **启用剪贴板**、**启用文件传输**，按需勾选 **启用隐私模式**。
   - 如果主机同时连着校园网/办公网等大网段，建议在 **设置 → 安全 → 使用 IP 白名单** 中仅放行远控专用局域网段（例如 `192.168.31.0/24`）。
2. Ubuntu 被控端也可直接通过命令行完成中文界面与固定密码配置：
   ```bash
   # 在 ~/.config/rustdesk/RustDesk_local.toml 的 [options] 下加入 lang = 'cn' 切换简体中文
   sudo rustdesk --password '<YOUR_PASSWORD>'
   sudo rustdesk --option verification-method use-permanent-password
   ```
3. 若被控端开启了防火墙，放行 TCP `21118`：
   - Ubuntu（UFW）：`sudo ufw allow 21118/tcp`
   - Windows：安装服务时通常会自动添加规则，如超时请检查公用/专用网络入站规则。
4. 在**控制端**的远程 ID 输入框中直接输入被控端的局域网 IP 即可连接；首次连接勾选 **记住密码**，后续双击直连。

## 2. 跨分辨率高清调优（1:1 视口对齐与防全屏白闪）

当控制端为高分屏（例如 Windows 11 `2560×1600 @ 150%` 缩放）或 1080p 屏幕时，建议让被控端分辨率精确匹配 RustDesk **最大化窗口的可用像素视口**（而非真全屏），既可 1:1 锐利显示，也可避开 Windows 11 下全屏切焦点时的顶部白闪：

1. **在被控端（Ubuntu X11）切换到对应分辨率档位**：
   - 使用 NVIDIA 单屏持久化 EDID 方案（见 [docs/nvidia-headless-edid.md](nvidia-headless-edid.md)）时，直接用 `vscreen` 或快捷键切换：
     - 1080p 控制端最大化窗口：`vscreen 2`（`1920×990`）
     - `2560×1600 @ 150%` Win11 控制端最大化窗口：`vscreen 3`（`2560×1486`）
     - 原生 `2560×1600`：`vscreen 4`
     - 恢复 1080p 本地实体屏：`vscreen 1`（`1920×1080`）
   - 若使用核显 DRM 虚拟屏方案，可用 `./scripts/virtual-display.sh enable --width 2560 --height 1486 --rate 60`。
2. **调整 RustDesk 远程窗口显示设置**（连接后点击顶部显示器图标 🖥）：
   - 视图模式选 **原始尺寸**（1:1 像素对齐，避免非整数倍缩放发糊）。
   - **画质** 选 **最佳画质**（2560 档位像素数是 1080p 的 2 倍，默认「平衡」画质文字边缘易发虚）。
   - 勾选 **真彩模式 (4:4:4)**，编解码选择 **`VP9`** 或 **`AV1`**。
   - 如需在远程画面中显示主机物理鼠标位置，在当前会话的 🖥 菜单中勾选 **显示远程光标**（全局设置中的「其它默认选项」仅对新添加的设备生效）。
3. **Windows 高分屏客户端额外设置**：
   - 右键 `rustdesk.exe` → **属性 → 兼容性 → 更改高 DPI 设置** → 勾选 **替代高 DPI 缩放行为** 并选择 **应用程序**。

## 3. 隐私模式（被控端黑屏）

- **前提**：被控端为已安装服务的 Windows 并在安全设置中允许隐私模式。
- **开启**：连接后在顶部显示器菜单勾选 **隐私模式**。
- **被控端强制退出**：按 `Ctrl + Alt + Del`。
- Linux X11 作为被控端时，软件黑屏受显卡驱动限制可能不生效；纯无头主机直接不接实体显示器并配合虚拟屏即可。

## 4. 跨公网自建中继服务器（`hbbs` + `hbbr`）

> 若希望使用 [KomeijiReimu/rustdesk](https://github.com/KomeijiReimu/rustdesk) 的 **同 ID 局域网 `LAN/WebRTC` 自动直连 + 跨公网中继兜底**，请直接按 [docs/rustdesk-lan-webrtc.md](rustdesk-lan-webrtc.md) 部署原生 `1.1.16` `.deb` 包与 `rd-lan-policy`（`TCP 21121`）。

如需纯 Docker 部署跨公网中继，可在具有公网 IP 的 Linux 服务器上使用 `docker/rustdesk-server/docker-compose.yml`。

### 4.1 放行云服务器防火墙 / 安全组端口

- **TCP**：`21115`, `21116`, `21117`
- **UDP**：`21116`

### 4.2 启动服务

```bash
cd docker/rustdesk-server
cp .env.example .env
# 编辑 .env，将 RUSTDESK_RELAY_HOST 改为你的服务器公网 IP 或域名
docker compose up -d
```

查看生成的公钥（客户端填入 **Key** 字段）：

```bash
cat ./data/id_ed25519.pub
```

Compose 文件默认开启 `-k _`，强制校验 Key，防止中继带宽被未授权客户端占用。

### 4.3 客户端填写服务器信息

在控制端与被控端的 RustDesk 中进入 **设置 → 网络 → 解锁网络设置 → ID/中继服务器**：
- **ID 服务器**：你的服务器公网 IP 或域名
- **中继服务器**：你的服务器公网 IP 或域名
- **Key**：`./data/id_ed25519.pub` 的完整内容

若客户端同时开启 Clash TUN，建议在 Clash 规则中将该服务器 IP/域名设为 `DIRECT`，避免视频流经代理二次绕行。
