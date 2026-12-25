# TUN

本文说明默认 TUN 配置、`auto-route` 与 `auto-redirect` 的依赖关系，以及启动失败的排查方法。

MTUN-XD 默认生成开启 TUN 的配置：

```yaml
tun:
  enable: true
  stack: mixed
  auto-route: true
  auto-redirect: true
  auto-detect-interface: true
  strict-route: true
  mtu: 1400
```

## auto-route 与 auto-redirect

| 选项 | 作用 |
| --- | --- |
| `auto-route` | 安装路由，使流量进入 Meta |
| `auto-redirect` | 安装 nftables / iptables 重定向，使 LAN 客户端透明走代理 |

`auto-redirect` 仅 Linux 支持，依赖 nftables 或 iptables，并要求 `auto-route: true`。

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
