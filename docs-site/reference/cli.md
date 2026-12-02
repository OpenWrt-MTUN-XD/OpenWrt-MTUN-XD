# 命令行

## 常用命令

```sh
mtun-xd status
mtun-xd version
mtun-xd doctor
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
```
