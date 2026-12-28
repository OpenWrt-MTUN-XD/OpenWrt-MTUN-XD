# 命令行

本文列出 MTUN-XD 的命令行入口及其用途。

## 常用命令

```sh
mtun-xd status
mtun-xd version
mtun-xd doctor
mtun-xd doctor --verbose
mtun-xd setup
mtun-xd ui
mtun-xd tool
mtun-xd expose status
```

## 安装与升级

```sh
mtun-xd setup        # 安装 / 修复核心、面板、配置工具
mtun-xd core         # 部署或升级 mihomo 核心
mtun-xd ui           # 更新 MetaCubeXD 面板
mtun-xd tool         # 更新配置工具
```

## 80 端口

```sh
mtun-xd expose on
mtun-xd expose off
mtun-xd expose status
```

## 诊断

```sh
mtun-xd doctor
mtun-xd corestate
mtun-xd panelinfo
```

`doctor` 会检查套件、内核、配置、面板、TUN、80 端口、GEO、磁盘、日志和残留，但**只报告，不删除**。
默认输出汇总结果；`doctor --verbose`（或 `-v`）输出逐项完整清单，方便排障。
GEO 检查按文件修改时间判断新鲜度：0–45 天显示正常，超过 45 天提示未更新；该时间表示上次内容变化，不是上次检查时间。

## 卸载

```sh
mtun-xd uninstall
mtun-xd uninstall --purge
mtun-xd uninstall --keep-config
```

## 维护

```sh
mtun-xd selfcheck
mtun-xd seed-panel
mtun-xd install-log
mtun-xd update-panel
```

- `selfcheck`：执行开机自检，检查并修复套件状态；会获取安装锁，抢不到时安静退出。等同于开机 `mtun-xd-selfcheck` 执行的那一步。
- `seed-panel`：按当前配置重写面板的 `config.js`，会获取安装锁，避免和换面板并发。
- `install-log [行数]`：读取 `/tmp/mtun-xd.install.log`，默认最后 40 行；只有以 `sh -s -- bg` 后台安装时才生成，日志不存在时返回失败。
- `update-panel`：只更新 MetaCubeXD 面板，不碰核心和配置工具；会获取安装锁。
