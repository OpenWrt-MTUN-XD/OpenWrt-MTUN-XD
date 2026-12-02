# 安装

## 支持环境

- OpenWrt / iStoreOS，x86_64 或 aarch64
- 有 `apk` 或 `opkg`
- 能访问 `mtun-xd.wxcircle.top`，或能手动下载安装包

## 在线安装

```sh
curl -fsSL https://mtun-xd.wxcircle.top/install.sh -o /tmp/mtun-xd-install.sh
sh /tmp/mtun-xd-install.sh
```

安装器会完成：

```text
1. 安装 / 升级套件包
2. 部署或复用 mihomo 核心
3. 初始化默认配置
4. 部署 GEO 数据
5. 部署 MetaCubeXD 面板与配置工具
6. 配置 80 端口访问
```

## 安装后检查

```sh
mtun-xd status
mtun-xd doctor
```

正常状态应包含：

```text
内核：运行中
面板：已安装
配置工具：已安装
诊断完成：0 项错误，0 项警告
```

浏览器访问：

```text
http://<路由器地址>/ui/
```

## 包下载顺序

安装器优先从 Cloudflare 的 `dist/` 取安装包：

```text
CF dist/ → GitHub Release / 镜像
```

CF 正在部署新版本时，可能短暂回退 GitHub；只要 SHA-256 校验通过，安装结果相同。
