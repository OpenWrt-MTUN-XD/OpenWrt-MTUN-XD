# 升级

## 升级套件

重新执行安装脚本即可：

```sh
curl -fsSL https://mtun-xd.wxcircle.top/install.sh -o /tmp/mtun-xd-install.sh
sh /tmp/mtun-xd-install.sh
```

配置和核心没有变化时，安装器不会重启内核。

## 只更新面板

```sh
mtun-xd ui
```

面板会从上游 MetaCubeXD Release 拉取，并校验 SHA-256。

## 只更新配置工具

```sh
mtun-xd tool
```

配置工具更新后会保留：

```text
/etc/mihomo/config.yaml
/etc/mihomo/ui/config
```

## 版本检查

```sh
mtun-xd version
mtun-xd status
```

输出中的套件、控制台、配置工具版本应一致；面板版本可以独立于套件版本。
