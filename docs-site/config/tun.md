# TUN

本文说明默认 TUN 配置、auto-route 与 auto-redirect 的依赖关系及启动失败的排查方法。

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

```text
auto-route     安装路由，让流量进入 Meta
auto-redirect  安装 nftables / iptables 重定向，让 LAN 客户端透明走代理
```

`auto-redirect` 仅 Linux 支持，依赖 nftables 或 iptables，并要求 `auto-route: true`。

## 常见启动失败

日志：

```text
Start TUN listening error: auto redirect:
conn.Receive: netlink receive: no such file or directory
```

通常并非 TUN 设备缺失，而是：

```text
nftables 模块未加载
内核 / 固件不支持 auto-redirect
```

处理顺序：

```sh
lsmod | grep nf_tables
nft list tables
```

如果 nftables 不可用：

```yaml
auto-redirect: false
```

然后：

```sh
/etc/init.d/mihomo restart
```

关闭 `auto-redirect` 后，路由器本机可以走 TUN；LAN 客户端需要额外的转发 zone 或 TPROXY 配置。

## 检查

```sh
ip link show Meta
ip -4 route show table 2022 | head
ip -4 rule | grep 9002
```

`Meta` 存在、table 2022 有路由、规则里有 9002，才说明 TUN 路由接管完成。

## 日志里的 connection refused

WAN 扫描或未开放的端口被 `auto-redirect` 接给 mihomo 时，会看到：

```text
dial DIRECT ... connection refused
```

该日志表示目标无监听服务，不代表端口已开放。
