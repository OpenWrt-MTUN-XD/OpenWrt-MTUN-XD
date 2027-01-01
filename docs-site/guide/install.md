# 安装

本文说明 MTUN-XD 在 OpenWrt / iStoreOS 上的安装步骤与安装后检查方法。

## 支持环境

- OpenWrt / iStoreOS，x86_64 或 aarch64
- 有 `apk` 或 `opkg`
- 能访问 `mtun-xd.wxcircle.top`，或能手动下载安装包

## 在线安装

```sh
curl -fsSL https://mtun-xd.wxcircle.top/install.sh -o /tmp/mtun-xd-install.sh
sh /tmp/mtun-xd-install.sh
```

安装器会依次完成：

1. 安装 / 升级套件包
2. 部署或复用 mihomo 核心
3. 初始化默认配置
4. 部署 GEO 数据
5. 部署 MetaCubeXD 面板与配置工具
6. 配置 80 端口访问

安装成功后会自动删除下载到 `/tmp` 的 `mtun-xd-install.sh`；安装失败则保留，方便重试与排查。后台模式（`install.sh bg`）下入口脚本在父进程退出时即删除，实际安装脚本副本为 `/tmp/mtun-xd.install.sh`，失败时保留。

## 安装后检查

```sh
mtun-xd status
mtun-xd doctor
```

`mtun-xd status` 正常输出示例（版本号以实际安装为准）：

```text
内核：1.19.36（运行中）
面板：<版本>
MTUN-XD：v1.0.0
```

`mtun-xd doctor` 正常输出：

```text
MTUN-XD 系统诊断

[正常] Mihomo 核心运行正常（1.19.36）
[正常] MetaCubeXD 面板运行正常（<版本>）
[正常] 配置 / TUN / 转发 / GEO / 磁盘 / 日志
[正常] 系统残留检查通过

诊断完成：12 项通过，0 错误，0 警告
```

需要逐项清单时执行 `mtun-xd doctor --verbose`；存在警告/错误时，`doctor` 会自动折叠正常项并展开异常项。

版本号读取失败时，面板或 MTUN-XD 行会显示 `已安装，但版本号无法读取`；这不等于组件缺失。

浏览器访问 `http://<路由器地址>/ui/`。

## GEO 数据更新

GEO 数据由 mihomo 内核自动更新：运行中每 24 小时检查一次；启动时若本地数据已超过 24 小时，也会立即检查。每次通过 ETag 条件请求与内容哈希对比上游，只有内容变化才替换文件并重新加载。`mtun-xd doctor --verbose` 按文件修改时间显示「GeoSite 数据最新（X 天）」或「GeoIP 数据最新（X 天）」，超过 45 天提示「GEO 数据已 X 天未更新」。

## 包下载顺序

安装器优先从 Cloudflare 的 `dist/` 取安装包，顺序是 `CF dist/` → GitHub Release / 镜像。Cloudflare 部署新版本期间，可能短暂回退至 GitHub；SHA-256 校验通过时，安装结果一致。

## 软件源索引更新

安装套件包前，安装器会尝试刷新一次 apk / opkg 索引，最多等待 30 秒。源不可达、数据库被占用或超时会明确告警并跳过本次刷新，继续使用本机已有缓存索引安装套件包，不会因此卡在第 1 步。
