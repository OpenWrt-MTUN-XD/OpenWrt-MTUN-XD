# 排错

本文按现象归类常见故障及对应处理步骤。

## 面板打不开

```sh
mtun-xd status
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1/ui/
```

若 9090 正常而 80 不可达：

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

先确认 nftables 可用；不可用时将 `auto-redirect` 置为 `false`，再重启内核。

## 拉取订阅失败

菜单入口：

`LuCI → 配置工具 → 节点导入 → 机场订阅`

若提示「无法连接订阅拉取接口」：

```sh
ls -l /www/cgi-bin/mihomo-sub
ls -l /etc/mihomo/ui/config/mihomo-sub
```

CGI 必须可执行，且软链目标存在。

各状态码与标识的含义见[节点导入](/guide/import#常见失败)。

## 上游 Release 的 tag 与包内版本不一致

触发条件：MetaCubeX/metacubexd 的 Release tag 与压缩包内 `index.html` 的 `appVersion` 不同。

安装器会先校验 Release 资产的 SHA-256，再读取包内实际版本。提示有两种：

```text
✔ 面板：已装 <实际版本>（上游标记 <tag 版本>，SHA-256 已校验；内容相同，未替换）
⚠️ 面板：上游标记 <tag 版本>、包内实为 <实际版本>（SHA-256 已校验）
```

处理方式：

- 安装器以包内实际版本为准，不中止安装。
- 已安装且内容相同时不会重复替换。
- 需要确认版本时执行 `mtun-xd status`，不要以 Release tag 为准。
- 这是上游发版问题，不需要修改本地配置；等上游发布修正版后再执行 `mtun-xd ui`。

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

提交问题时不得包含 secret、订阅地址或节点密码。
