# TUN

本文说明默认 TUN 配置、`auto-route` 与 `auto-redirect` 的依赖关系，以及启动失败的排查方法。

MTUN-XD 默认生成开启 TUN 的配置：

```yaml
tun:
  mtu: 1500
  gso: true
  stack: mips
  enable: true
  auto-route: true
  dns-hijack:
    - any:53
    - tcp://any:53
  strict-route: true
  gso-max-size: 65536
  auto-redirect: true
  auto-detect-interface: true
  route-exclude-address:
    - fc00::/7
    - fe80::/10
    - 10.0.0.0/8
    - 100.64.0.0/10
    - 172.16.0.0/12
    - 192.168.0.0/16
```

## TUN 栈与生成器联动

生成器可以选 `mips / mixed / system / gvisor` 四种 TUN 栈，默认 `mips`、`mtu: 1500`。切到其它栈时会按栈同步输出对应字段：

| TUN 栈 | 生成器输出 |
| --- | --- |
| `mips` | 默认 `mtu: 1500`（常规网络均衡值，不是链路探测；可在 MTU 字段按实际 WAN 修改） |
| `system` / `gvisor` / `mixed` | 若 MTU 仍是原默认 `1500`，切栈时自动改为 `1400`（可在 MTU 字段按实际 WAN 调整） |

- `mips` 是 mihomo 自研用户态 IP 栈，需要内核 **v1.19.31+**（推荐 v1.19.32+，当前套件内核 1.19.36 已支持）
- 生成器不输出 `congestion-controller`（上游默认 `cubic`，仅对 `mips` 的 TCP-TUN 生效）
- 单栈 IPv6 走节点时输出的 `inet6-address` 位于 `auto-redirect` 与 `auto-detect-interface` 之间
- 手动改过的 MTU 不会被切栈覆盖；只有仍为默认值时才自动跟随
- `auto-redirect: true` 时自动配置防火墙规则重定向 TCP 流量；TUN 栈与 MTU 设置只作用于走 TUN 的流量（如 UDP / ICMP）

## MTU / IPv6 建议（只提示）

顶部状态栏（步骤条旁「等待配置 / 配置已生成…」那一块）会在**当前设置与建议不一致**时显示一条只读建议，显示在摘要行上方；一致时不显示，也不会改动表单或生成结果。未导入节点时建议不成立、不计算（仅清理旧显示）；建议只在配置成功生成后显示，生成失败时不显示。

WAN 环境通过只读的 `GET /cgi-bin/mihomo-apply?net=1`（沿用写盘接口的 Bearer secret）探测：取 IPv4 与 IPv6 默认路由设备（存在时）的接口 MTU 最小值，只接受 `1280–1500`；读不到或超出范围视为未知。同时判断是否存在 IPv6 默认路由。页面先用静态经验值渲染，探测返回后刷新；请求失败保持回退，不弹错。

- MTU：
  - 文案统一为「先动作、后状态」：动作部分保持琥珀色，逗号后的当前值 / 原因用状态栏正文色区分；模板 `建议将 MTU 改为 <推荐值>，当前 <当前值或未填>；<原因>`，例如 `建议将 MTU 改为 1400，当前 1492；QUIC/UDP 节点兼容优先`、`建议将 MTU 改为 1492，当前 1500；WAN 接口 MTU 1492`；未填时写 `当前未填`
  - `mips` 且实际写入配置的节点里没有 QUIC/UDP 外层 → WAN 已知时建议 WAN MTU（`1500` 合法），WAN 未知时建议 `1500`
  - WAN 探测失败时按 1500 经验值回退；如果实际为 PPPoE（1492），以 WAN 实测为准手动调整
  - 含 QUIC/UDP 外层节点或非 mips 栈 → `min(WAN MTU, 1400)`；WAN 未知时建议 `1400`
  - QUIC/UDP 外层按**实际写入配置的节点**判断（与 `SplitEngine._activeProxies()` 同源；一机一IP 按全部节点，识别失败时保守回退全部导入节点）：`hysteria` / `hysteria2` / `tuic` / `wireguard` / `shadowquic` / `masque` / `openvpn` / `tailscale` / `zerotier` / `easytier`，以及规范化后的 `net` / `network: quic`
  - `udp`、`udp-over-tcp`、`ip-version` 不参与 MTU 分类
  - 原因按真正约束推荐值的来源：`WAN 接口 MTU <值>`（WAN 已知且推荐值等于 WAN MTU，包括 WAN MTU 低于 1400 的 QUIC/UDP 场景）/ `QUIC/UDP 节点兼容优先` / `非 mips 栈保守值` / `WAN 未探测到，按常规值`
- IPv6：
  - WAN 未知：保持静态回退（当前关闭 → `建议开启 IPv6 双栈，当前关闭`；单栈 IPv6 走节点 → `建议改用普通 IPv6 双栈，当前单栈 IPv6 走节点`；双栈正常 → 不提示）
  - WAN 有 IPv6：同上
  - WAN 无 IPv6：`ipv6=false` 不提示；开启普通双栈 → `建议关闭 IPv6 或启用单栈 IPv6 走节点，当前开启`；`ipv6=true` 且「单栈 IPv6 走节点」→ 不提示
  - 一机一IP 恒关 IPv6，不提示；`ip-version: ipv4` 只控制连接节点时的地址族，不当作「节点没有 IPv6 出口」

这里的「均衡值 / 保守值 / 兼容优先」是静态经验参考，不代表协议栈强制值；**协议栈与实际链路 MTU 是两个维度**。WAN MTU 取的是默认路由设备的接口值，不探测到节点的真实 PMTU，也不主动验证服务端是否支持 IPv6；实际链路 MTU 不同请以 WAN 为准。

## auto-route 与 auto-redirect

| 选项 | 作用 |
| --- | --- |
| `auto-route` | 安装路由，使流量进入 Meta |
| `auto-redirect` | 安装 nftables / iptables 重定向，使 LAN 客户端透明走代理 |

`auto-redirect` 仅 Linux 支持，依赖 nftables 或 iptables，并要求 `auto-route: true`。

配置工具中关闭「自动路由」时会自动取消并禁用「自动重定向」；生成器兜底输出 `auto-redirect: false`。

## 常见启动失败

```text
Start TUN listening error: auto redirect:
conn.Receive: netlink receive: no such file or directory
```

该错误通常不是 TUN 设备缺失，而是以下两种情况：

- nftables 模块未加载
- 内核或固件不支持 `auto-redirect`

排查顺序：

1. 确认 nftables 可用。
2. 不可用时关闭 `auto-redirect`。
3. 重启内核。

```sh
lsmod | grep nf_tables
nft list tables
```

nftables 不可用时，将配置中的 `auto-redirect` 设为 `false`，随后重启内核：

```sh
/etc/init.d/mihomo restart
```

关闭 `auto-redirect` 后，路由器本机仍可走 TUN；LAN 客户端需要额外的转发 zone 或 TPROXY 配置。

## 检查

```sh
ip link show Meta
ip -4 route show table 2022 | head
ip -4 rule | grep 9002
```

`Meta` 存在、table 2022 有路由、规则中存在 9002，才说明 TUN 路由接管完成。

## 日志中的 connection refused

WAN 扫描或未开放端口被 `auto-redirect` 交给 mihomo 时，会出现：

```text
dial DIRECT ... connection refused
```

对 `23`、`8545` 这类没有监听的端口，该日志只表示目标没有监听服务。但若 WAN IP 已变化而 mihomo 的 auto-redirect 本地地址集合没有刷新，已在监听的 WAN 本机服务（如 22、80、443）也可能被这条路径绕过 WAN input 防火墙命中——见下一节。

## WAN 重拨换 IP 后（auto-redirect 本地地址集合）

mihomo 只在启动时把本地地址快照进 `inet4_local_address_set` / `inet6_local_address_set`。PPPoE 重拨换了公网 IP，或 DHCP 换租约拿到新地址后，新 WAN IP 不在集合里，`prerouting` 的 auto-redirect 就会把 WAN 入站 TCP 也送进 TUN；mihomo 再按 GeoIP/cn 走 DIRECT 拨回本机 WAN IP。

MTUN-XD 自带 `/etc/hotplug.d/iface/90-mtun-xd-wan`：netifd 发出 WAN `ifup`/`ifupdate` 后 1 秒核对接口地址，缺哪个就把哪个直接补进 `inet mihomo` 的本地地址集合（不重启核心、不断连接）；补集合失败才兜底重启一次 mihomo。通常拿到新 WAN IP 后约 **1–2 秒**修复。

排查当前集合是否包含 WAN IP：

```sh
wanip=$(ifstatus wan | jsonfilter -e '@["ipv4-address"][0].address')
nft get element inet mihomo inet4_local_address_set "{ $wanip }"
```

有输出（退出码 0）表示 WAN IP 已在集合内，CIDR 网段覆盖也算；报 `No such file or directory` 表示不在集合里。找不到且 guard 未生效时，可先手工重启内核让集合按当前地址重建：

```sh
/etc/init.d/mihomo restart
```

静态 WAN IP 不会变化；二级路由拿主路由私网 IP 时，`10.0.0.0/8`、`172.16.0.0/12`、`192.168.0.0/16` 等私网目标在 redirect 前就已 `return`，通常不受影响。
