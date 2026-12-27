# 升级

本文说明 MTUN-XD 套件与面板的升级方式及版本核对口径；配置工具随套件发布，不单独设版本。

## 维护中心的服务启停

维护中心顶部只有一个启停按钮，按钮内只有「启动/停止」「服务」文字和一个状态小圆点：已停止时蓝色按钮显示「启动 ● 服务」、灰色圆点；运行中时红色按钮显示「停止 ● 服务」、绿色圆点。点击后按钮暂时禁用，状态胶囊与运行日志显示「启动中…」/「停止中…」，启动最多等待 90 秒；升级期间按钮会锁定，结束后按实际状态恢复。若状态查询失败，状态胶囊显示「异常」，按钮恢复可点以便重试。

## 升级套件

重新执行安装脚本即可：

```sh
curl -fsSL https://mtun-xd.wxcircle.top/install.sh -o /tmp/mtun-xd-install.sh
sh /tmp/mtun-xd-install.sh
```

配置与内核均无变化时，安装器不重启内核。

从旧日期版本（如 `2027.01.28`）升级到首个 SemVer 版本需手动重新执行一次安装脚本；已安装的旧版维护中心仍运行旧代码，不会自动提示该更新。安装器只在旧日期→SemVer 首次迁移时显式允许 opkg 完成版本命名空间切换（apk 本地包安装本身允许降级）；从 SemVer 版本起维护中心按 SemVer 规则比较版本。

## 只更新面板

```sh
mtun-xd ui
```

面板从上游 MetaCubeXD Release 拉取，并校验 SHA-256。

## 只更新配置工具

```sh
mtun-xd tool
```

配置工具与 MTUN-XD 共用一个版本号，`mtun-xd tool` 只用于重新对齐/修复配置工具。更新会整目录重铺 `/etc/mihomo/ui/config`，对该目录的本地修改不保留。主题相关脚本有两份：`/etc/mihomo/ui/config/theme.js` 负责面板跟随 LuCI 明暗，重铺后由套件重新写入；`/etc/mihomo/ui/config/theme-hint.js` 负责配置工具页的明暗判断，随安装包一起铺回。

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

输出三行，依次为内核、面板、MTUN-XD。MTUN-XD 版本优先取包管理器登记的套件版本并去除固件包的 `-rN` 后缀；包登记缺失时回退到 `state.js` 的 `APP_VERSION`。配置工具随套件发布，不单独显示版本。面板来自上游 MetaCubeX/metacubexd，版本独立演进，不要求与套件对齐。
