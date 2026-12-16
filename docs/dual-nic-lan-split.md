# 双网卡分流：有线上网 + Wi-Fi 专用局域网远控

当 Linux 主机同时接入**有线网卡（用于上网，例如校园网/办公网）**和**无线网卡（用于与笔记本组成局域网跑 RustDesk / SSH）**时，可以通过 NetworkManager 将 Wi-Fi 连接设为“仅限本网段局域网，不作为默认网关”，防止抢占默认出口或污染 DNS。

## 1. 查看当前连接名与路由优先级

```bash
nmcli -f NAME,TYPE,DEVICE,AUTOCONNECT connection show
ip route
```

记下用于局域网的 Wi-Fi 连接名（下文用 `<WIFI_CONN>` 代替，例如 `MyLabWiFi`）。

## 2. 将 Wi-Fi 锁定为纯局域网通道

```bash
nmcli connection modify "<WIFI_CONN>" \
  ipv4.never-default yes \
  ipv4.ignore-auto-dns yes \
  ipv6.never-default yes \
  ipv6.ignore-auto-dns yes

nmcli connection up "<WIFI_CONN>"
```

生效后的路由效果：
- **所有外网流量与 DNS**：统一走有线网卡（默认网关唯一，Clash TUN 的 `auto-detect-interface` 也会稳定选择有线出口）。
- **Wi-Fi 所在网段（如 `192.168.x.0/24`）**：保留内核直连路由（`scope link`），RustDesk IP 直连与 SSH 流量直接走 Wi-Fi 局域网，且不受 Clash TUN 劫持。
- 即使该 Wi-Fi 路由器本身不接外网（纯内网路由器），主机仍可正常通过有线网上网。

## 3. 验证路由分流

```bash
# 查看默认路由：应仅保留有线网卡的 default 路由
ip route | grep '^default'

# 查看局域网设备路由：应直接走 Wi-Fi 网卡
ip route get <笔记本在Wi-Fi局域网的IP>
```

## 4. 恢复该 Wi-Fi 用于上网

如果以后拔掉网线、需要临时用该 Wi-Fi 上网：

```bash
nmcli connection modify "<WIFI_CONN>" \
  ipv4.never-default no \
  ipv4.ignore-auto-dns no \
  ipv6.never-default no \
  ipv6.ignore-auto-dns no

nmcli connection up "<WIFI_CONN>"
```
