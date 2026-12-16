# RustDesk 自建中继 + LAN/WebRTC 局域网直连配置指南

本指南基于 [KomeijiReimu/rustdesk](https://github.com/KomeijiReimu/rustdesk)（`1.5.5-5` 及以上版本）与官方开源 `rustdesk-server` `1.1.16`，实现同一设备 ID 的自动选路：

- **同局域网**：先经自建服务器完成 ID 寻址、加密登录与 `TCP 21121` 授权验签，随后自动切换到点对点加密 **`LAN/WebRTC`**（UDP）并释放中继连接，视频与键鼠流量留在本网段内。
- **跨公网**：离开局域网后自动回退走自建 `hbbr` 中继，使用同一个设备 ID 连接，不改变操作习惯。

## 1. 在 Linux 云服务器安装原版 `hbbs` / `hbbr` `1.1.16`

`KomeijiReimu/rustdesk` 的局域网授权服务 `rd-lan-policy` 会严格校验 `rustdesk-hbbs.service` 的启动参数、工作目录与启动日志，要求使用官方 `.deb` 原版无参运行的 `hbbs 1.1.16`（不通过 Docker 或 `.env` 改写参数）。

在 Ubuntu / Debian（x86-64）云服务器上执行：

```bash
mkdir -p /tmp/rd-install && cd /tmp/rd-install
curl -fsSLO https://github.com/rustdesk/rustdesk-server/releases/download/1.1.16/rustdesk-server-hbbs_1.1.16_amd64.deb
curl -fsSLO https://github.com/rustdesk/rustdesk-server/releases/download/1.1.16/rustdesk-server-hbbr_1.1.16_amd64.deb
sudo apt-get update
sudo apt-get install -y python3-cryptography libseccomp2 ./rustdesk-server-hbbs_1.1.16_amd64.deb ./rustdesk-server-hbbr_1.1.16_amd64.deb
rm -rf /tmp/rd-install
```

收紧私钥权限（`rd-lan-policy` 要求 `id_ed25519` 为 `root` 所有且权限 `0600`），并查看公钥（客户端填入 **Key**）：

```bash
sudo chmod 600 /var/lib/rustdesk-server/id_ed25519
sudo chmod 644 /var/lib/rustdesk-server/id_ed25519.pub
cat /var/lib/rustdesk-server/id_ed25519.pub
```

确认两个服务均为 `active`：

```bash
systemctl is-active rustdesk-hbbs rustdesk-hbbr
```

## 2. 部署并验证 `rd-lan-policy` 授权服务（TCP `21121`）

在云服务器上拉取 `KomeijiReimu/rustdesk` 配套的 `policy.py` 与 systemd 单元：

```bash
curl -fsSL https://raw.githubusercontent.com/KomeijiReimu/rustdesk/1.5.5-6/res/lan-policy/policy.py -o /tmp/policy.py
curl -fsSL https://raw.githubusercontent.com/KomeijiReimu/rustdesk/1.5.5-6/res/lan-policy/rd-lan-policy.service -o /tmp/rd-lan-policy.service
sudo install -d -o root -g root -m 0755 /usr/local/lib/rd-lan-policy
sudo install -o root -g root -m 0644 /tmp/policy.py /usr/local/lib/rd-lan-policy/policy.py
sudo install -o root -g root -m 0644 /tmp/rd-lan-policy.service /etc/systemd/system/rd-lan-policy.service
rm -f /tmp/policy.py /tmp/rd-lan-policy.service

sudo systemctl daemon-reload
sudo systemctl start rd-lan-policy.service
systemctl is-active rd-lan-policy.service
```

先在回环地址 `127.0.0.1:21121` 验证 `RDLP0001` 证书与 Ed25519 challenge 签名：

```bash
python3 - <<'PY'
import base64, os, socket, struct, time
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

pub_b64 = open("/var/lib/rustdesk-server/id_ed25519.pub", "rb").read().strip()
root_pub = Ed25519PublicKey.from_public_bytes(base64.b64decode(pub_b64))

with socket.create_connection(("127.0.0.1", 21121), timeout=3) as s:
    cert = b""
    while len(cert) < 112:
        chunk = s.recv(112 - len(cert))
        assert chunk, "EOF reading cert"
        cert += chunk
    assert cert[:8] == b"RDLP0001"
    body, cert_sig = cert[8:48], cert[48:112]
    root_pub.verify(cert_sig, b"RustDesk/LAN/cert/v1\0" + body)
    del_pub = Ed25519PublicKey.from_public_bytes(body[:32])
    expiry = struct.unpack("!Q", body[32:40])[0]
    assert expiry > time.time()
    chal = os.urandom(32)
    s.sendall(chal)
    sig = b""
    while len(sig) < 64:
        chunk = s.recv(64 - len(sig))
        assert chunk, "EOF reading sig"
        sig += chunk
    del_pub.verify(sig, b"RustDesk/LAN/allow/v1\0" + chal)
print("OK: RDLP0001 verified")
PY
```

验签通过后，通过 systemd drop-in 监听 `0.0.0.0:21121` 并启用开机自启：

```bash
sudo install -d -o root -g root -m 0755 /etc/systemd/system/rd-lan-policy.service.d
sudo tee /etc/systemd/system/rd-lan-policy.service.d/listen.conf >/dev/null <<'EOF'
[Service]
Environment=RDLP_BIND=0.0.0.0
EOF
sudo chmod 644 /etc/systemd/system/rd-lan-policy.service.d/listen.conf
sudo systemctl daemon-reload
sudo systemctl restart rd-lan-policy.service
sudo systemctl enable rd-lan-policy.service
```

## 3. 放行云服务器安全组 / 防火墙端口

在云服务商控制台的入站安全组规则中放行（**源端口范围**保持 `*`，端口填在**目标端口范围**）：

- **TCP**：`21115-21117,21121`
- **UDP**：`21116`

## 4. 两端客户端配置与 Clash 直连规则

1. 控制端与被控端均安装 [KomeijiReimu/rustdesk](https://github.com/KomeijiReimu/rustdesk) `1.5.5-5` 或更高版本。
2. 两端进入 **设置 → 网络 → 解锁网络设置 → ID/中继服务器**，填入：
   - **ID 服务器**：`<SERVER_IP>`
   - **中继服务器**：`<SERVER_IP>`
   - **API 服务器**：留空（开源 `hbbs`/`hbbr` 不提供 API 服务）
   - **Key**：第 1 步输出的 `id_ed25519.pub` 完整内容
   - Ubuntu 被控端也可通过命令行设置：
     ```bash
     sudo rustdesk --option custom-rendezvous-server <SERVER_IP>
     sudo rustdesk --option relay-server <SERVER_IP>
     sudo rustdesk --option key '<HBBS_PUBKEY>'
     sudo systemctl restart rustdesk
     ```
3. 触发 `LAN/WebRTC` 的必要设置：
   - 取消勾选 **使用 WebSocket**（若开启 WebSocket 会尝试连接 `21118` 并跳过 `LAN/WebRTC`）。
   - 关闭 **强制走中继**、RustDesk 内部代理与被控端 **IP 白名单**（启用 IP 白名单会跳过 `LAN/WebRTC` 切换）。
   - 连接时输入被控端的 **设备 ID**（不要直接输入局域网 IP）。
4. 若客户端开启了 Clash / Mihomo 代理，需将自建服务器加入**前置直连规则**，避免代理节点丢弃 `UDP 21116` 注册回包导致一直卡在「正在接入 RustDesk 网络」：
   ```yaml
   - IP-CIDR,<SERVER_IP>/32,DIRECT,no-resolve
   ```
   若在 Windows 上开启 Clash TUN 后局域网 UDP 源端口被改写，可在 TUN 设置的 **排除网段（Route Exclude Address）** 中加入局域网网段（例如 `192.168.x.0/24`）。

连接成功后，在被控端日志 `~/.local/share/logs/RustDesk/server/rustdesk_rCURRENT.log` 中可见：

```text
Authenticated LAN/WebRTC committed; relay released
```

## 5. 多网卡 / Docker 网桥主机修复（防止 `LAN/WebRTC` 建链后退回中继）

当 Linux 被控端同时存在**运行中的 Docker 网桥**（如 `br-*` 分配 `172.16.0.0/12`）或**另一块有线网卡**时，RustDesk 的 ICE 候选列表会包含这些接口 IP。主机以 Docker 网桥 IP 经局域网 Wi-Fi 口向外发 WebRTC 探测包时，会被 Docker 的 `POSTROUTING MASQUERADE` 改写为随机源端口；对端收到后识别为 `prflx` 而非 `host`，导致 `lan_pair()` 校验失败并在毫秒级中止 WebRTC、退回中继。

在被控端添加一条仅作用于主机 `OUTPUT` 链的 `iptables` 规则（容器流量走 `FORWARD` 链不受影响），并做成开机自启服务（将 `<LAN_IFACE>` 替换为局域网远控网卡名，如 `wlan0` / `wlx...`）：

```bash
sudo tee /etc/systemd/system/rustdesk-lan-webrtc-fix.service >/dev/null <<'EOF'
[Unit]
Description=Prevent non-LAN source IPs (Docker/Ethernet) from leaking onto LAN Wi-Fi for RustDesk WebRTC
After=network-online.target docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '/usr/sbin/iptables -C OUTPUT -o <LAN_IFACE> -s 172.16.0.0/12 -j DROP 2>/dev/null || /usr/sbin/iptables -I OUTPUT 1 -o <LAN_IFACE> -s 172.16.0.0/12 -j DROP'
ExecStop=/bin/sh -c '/usr/sbin/iptables -D OUTPUT -o <LAN_IFACE> -s 172.16.0.0/12 -j DROP 2>/dev/null || true'

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload && sudo systemctl enable --now rustdesk-lan-webrtc-fix.service
```

## 6. 60 FPS 流畅度与编码器选择

- **解锁 60 FPS**：RustDesk 默认帧率上限为 `30`。在远程窗口顶部 🖥 → **画质 → 自定义画质** 中将帧率调整为 `60`。
- **NVIDIA 独显推荐 `H265` 硬编**：在 `2560×1486 @ 60fps` 高码率下，`VP9 + 4:4:4` 属于 CPU 软件编码，高动态画面容易出现编码耗时飙升或关键帧闪烁；改用 **`H265`** 并在控制端 **设置 → 常规** 开启 **硬件编解码**，由被控端 NVIDIA `hevc_nvenc` 硬编与控制端硬解协同，可稳定 60 FPS 并显著降低主机 CPU 占用。

## 7. 跨子网三层内网直连与常见回退排查

- **有线 + 无线跨子网三层直通（如校园网 / 企业网）**：若被控端千兆有线口与控制端无线分属不同 `172.16.0.0/12` 子网但路由三层直通、无 NAT 隔离，可走有线网卡直接建立 `LAN/WebRTC`（绕开不稳定的 USB Wi-Fi）：
  1. 在被控端有线连接添加内网静态路由（绕过本机代理 TUN），并在控制端代理 TUN 的 **排除网段** 中加入内网段（如 `172.16.0.0/12`）：
     ```bash
     nmcli connection modify "<WIRED_CONN>" +ipv4.routes "172.16.0.0/12 <WIRED_GW>"
     nmcli connection up "<WIRED_CONN>"
     ```
  2. 若被控端同时运行 Docker 网桥（常见如 `172.30.0.0/15`），在 `rustdesk-lan-webrtc-fix.service` 中补充阻止该网桥源地址从有线口泄漏的 `OUTPUT` 规则，避免触发 `MASQUERADE` 破坏 `lan_pair()`。
- **晚高峰跨境中继抖动导致未切换 `LAN/WebRTC`**：客户端访问 `rd-lan-policy`（`TCP 21121`）的内置超时较短（约 `700ms`），当客户端到中继服务器的 RTT 抖动超过阈值时会直接放弃局域网升级并停留在中继；改用低延迟就近中继服务器，或在同内网时临时使用被控端内网 IP 直连（端口 `21118`）可规避。
- **断线重连后停留在中继**：`LAN/WebRTC` 仅在全新登录握手时触发，网络闪断后的自动重连不会重新发起局域网升级；手动关闭会话窗口重新连接即可恢复直连。
- **USB Wi-Fi 满码率偶发掉线**：廉价 USB Wi-Fi 在 60 FPS 满码率下容易因驱动省电或队列拥塞断流；若只能走 USB Wi-Fi，建议在自定义画质中适当限制码率（如 20–40 Mbps）并关闭无线驱动省电模式。
