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

nftables 不可用时，将配置中的 `auto-redirect` 设为 `false`，然后重启内核：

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

该日志表示目标没有监听服务，不代表端口已开放。
