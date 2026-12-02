# 文件与路径

本文列出 MTUN-XD 在路由器端与仓库端的文件位置。

## 路由器端

```text
/usr/sbin/mtun-xd                主控制脚本
/etc/init.d/mihomo               mihomo 服务
/etc/mihomo/config.yaml          运行配置
/etc/mihomo/mihomo               核心二进制
/etc/mihomo/ui/                  MetaCubeXD 面板
/etc/mihomo/ui/config/           配置工具
/www/cgi-bin/mihomo-apply        配置写盘接口
/www/cgi-bin/mihomo-sub          订阅拉取接口
/etc/mihomo-toolpass             配置工具密码
```

## 临时文件

```text
/tmp/mtun-xd.*                   安装 / 校验 / 日志
/tmp/mihomo-sub.*                订阅临时文件
/tmp/mihomo-sub-err.*            订阅错误输出
```

## 配置保留

`uninstall` 默认保留：

```text
/etc/mihomo/config.yaml
/etc/mihomo/geoip.metadb
/etc/mihomo/GeoSite.dat
/etc/mihomo-toolpass
```

`--purge` 才会删除这些内容。

## 仓库端

```text
package/            套件文件
control/            包生命周期脚本
install.sh          在线安装 / 修复入口
generator/          配置生成器源码
deploy/             80 端口适配脚本
dist/               发布产物，勿手工修改
docs-site/          本文档站源码
```
