# 升级

本文说明套件、面板与配置工具的升级方式及版本核对口径。

## 升级套件

重新执行安装脚本即可：

```sh
curl -fsSL https://mtun-xd.wxcircle.top/install.sh -o /tmp/mtun-xd-install.sh
sh /tmp/mtun-xd-install.sh
```

配置与内核均无变化时，安装器不重启内核。

## 只更新面板

```sh
mtun-xd ui
```

面板从上游 MetaCubeXD Release 拉取，并校验 SHA-256。

## 只更新配置工具

```sh
mtun-xd tool
```

更新会整目录重铺 `/etc/mihomo/ui/config`，对该目录的本地修改不保留。主题相关脚本有两份：`/etc/mihomo/ui/config/theme.js` 负责面板跟随 LuCI 明暗，重铺后由套件重新写入；`/etc/mihomo/ui/config/theme-hint.js` 负责配置工具页的明暗判断，随安装包一起铺回。

需要保留的只有 `/etc/mihomo/config.yaml`。页面中的节点与规则不写入浏览器存储，刷新或关闭页面即清空。

## 版本检查

套件版本只查包登记，输出一行：

```sh
mtun-xd version
```

组件状态与版本：

```sh
mtun-xd status
```

输出四行，依次为内核、面板、控制台、配置工具。控制台版本随套件包登记，配置工具版本取自 `state.js` 的 `APP_VERSION`，两者应与套件版本一致；面板来自上游 MetaCubeX/metacubexd，版本独立演进，不要求与套件对齐。
