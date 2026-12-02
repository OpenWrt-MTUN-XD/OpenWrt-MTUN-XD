# 升级

本文说明套件、面板与配置工具的升级方式及版本核对口径。

## 升级套件

重新执行安装脚本即可：

```sh
curl -fsSL https://mtun-xd.wxcircle.top/install.sh -o /tmp/mtun-xd-install.sh
sh /tmp/mtun-xd-install.sh
```

配置与核心均无变化时，安装器不重启内核。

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

套件版本只查包登记，一行：

```sh
mtun-xd version
```

组件状态与版本：

```sh
mtun-xd status
```

四行依次是内核、面板、控制台、配置工具。控制台版本随套件包登记，配置工具版本取自 `state.js` 的 `APP_VERSION`，这两项应与套件版本一致；面板来自上游 MetaCubeX/metacubexd，版本独立演进，不要求和套件对齐。
