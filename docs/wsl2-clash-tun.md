# WSL2 Mirrored 网络与双机 Clash TUN 共存指南

本文整理在局域网内、Linux 工作站与 Windows 笔记本（WSL2）**双方均开启 Clash TUN 模式**时，实现 SSH 互通和 WSL2 正常访问公网的关键配置。

## 1. Windows 侧 WSL2 配置（`%USERPROFILE%\.wslconfig`）

```ini
[wsl2]
networkingMode=mirrored
dnsTunneling=true
autoProxy=true
```

在 `mirrored` 模式下，WSL2 直接共享 Windows 宿主机的局域网 IP（例如 `192.168.x.x`），由 Windows Hyper-V 防火墙控制入站流量。

## 2. 允许局域网 SSH 连入 WSL2

### 2.1 在 WSL2 内启动 `sshd`

确认 `openssh-server` 已监听 `0.0.0.0`（建议使用 `2222` 以避免与 Windows OpenSSH 冲突）：

```bash
sudo ss -ltnp 'sport = :2222'
```

### 2.2 在 Windows 管理员 PowerShell 放行 Hyper-V 防火墙

运行仓库内置脚本：

```powershell
.\scripts\wsl-mirrored-ssh-firewall.ps1 -Port 2222
```

或手动执行单条命令：

```powershell
New-NetFirewallHyperVRule -Name "WSL-SSH-Inbound-2222" `
  -DisplayName "WSL SSH Inbound (TCP 2222)" `
  -Direction Inbound `
  -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' `
  -Protocol TCP `
  -LocalPorts 2222 `
  -Profile Any `
  -Action Allow
```

## 3. 修复开启 Clash Verge Rev TUN 后 WSL2 无法访问 HTTPS 的问题

### 典型症状

- 小响应请求（如 `curl -I http://www.baidu.com` 或 `curl -I http://www.google.com`）返回 `200 OK`
- 任何 HTTPS 请求（TLS 握手超过 1500 字节）或完整网页 `GET` 请求全部超时，接收 `0 bytes`
- 在 WSL 内执行 `ip link show` 可看到镜像的 TUN 网卡（如 `eth2`）MTU 为 `9000`

### 原因

Clash Verge Rev 界面中 TUN 设置的 MTU 输入框默认显示的 `1500` 仅为占位提示。未手动输入并保存时，Mihomo 内核按默认 `mtu: 9000` 创建虚拟网卡；WSL2 `mirrored` 模式将该网卡镜像到 Hyper-V 虚拟交换机后，超过 `1500` 字节的回包被直接丢弃。

### 修复方法

1. 打开 Windows 上的 **Clash Verge Rev → 设置 → 虚拟网卡模式（Tun Mode）设置**。
2. 点进 **最大传输单元（MTU）** 输入框，手动键入 **`1500`** 并点击 **保存**。
3. 关闭再重新打开一次 **虚拟网卡模式**，使虚拟网卡按 `1500` 重建。

### 验证

在 Windows PowerShell 确认 TUN 网卡 `NlMtu` 为 `1500`：

```powershell
Get-NetIPInterface -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -match 'Mihomo|Meta|WLAN' } | Select-Object InterfaceAlias,NlMtu
```

在 WSL2 内验证镜像网卡 MTU 与 HTTPS 连通性：

```bash
ip link show | grep -E 'eth[0-9]:'
curl -sS -o /dev/null -w "BAIDU HTTP %{http_code} (%{time_total}s)\n" --max-time 6 https://www.baidu.com
curl -sS -o /dev/null -w "GOOGLE HTTP %{http_code} (%{time_total}s)\n" --max-time 6 https://www.google.com
```

## 4. Linux 侧 Clash TUN 局域网直连校验

在 Linux 工作站上确认目标局域网 IP 走物理网卡而非 TUN 网卡：

```bash
ip route get <目标局域网IP>
ip rule
```

Clash Meta / Mihomo 开启 `auto-route` 时通常会自动生成 `lookup main suppress_prefixlength 0` 规则放行同网段直连；若跨子网访问（如校园网不同网段），请在 Clash 规则或 `tun.route-exclude-address` 中显式排除目标私有网段。
