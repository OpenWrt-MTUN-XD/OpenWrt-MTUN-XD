# 排错

## 面板打不开

```sh
mtun-xd status
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1/ui/
```

如果 9090 正常、80 不通：

```sh
mtun-xd expose status
mtun-xd expose on
```

## TUN 不生效

```sh
ip link show Meta
ip -4 route show table 2022 | head
ip -4 rule | grep 9002
```

如果日志出现：

```text
auto redirect: netlink receive: no such file or directory
```

先检查 nftables；不可用时把 `auto-redirect` 改为 `false`，再重启内核。

## 拉取订阅失败

菜单入口：

```text
LuCI → 配置工具 → 节点导入 → 机场订阅
```

如果提示“无法连接订阅拉取接口”：

```sh
ls -l /www/cgi-bin/mihomo-sub
ls -l /etc/mihomo/ui/config/mihomo-sub
```

CGI 必须可执行，且软链目标存在。

## 上游面板版本错标

安装器会校验 SHA-256；如果 tag 与包内 `appVersion` 不一致，会按包内实际版本安装并提示。

## 彻底清理

```sh
mtun-xd uninstall --purge
```

执行前先备份 `/etc/mihomo` 与 `/etc/mihomo-toolpass`。

## 收集诊断

```sh
mtun-xd doctor
mtun-xd status
logread | grep -i mihomo | tail -50
```

提交问题时不要包含 secret、订阅地址或节点密码。
