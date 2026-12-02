# 部署本文档

本文说明文档站的构建、部署与内容维护。

文档站为独立 VitePress 站点，不纳入安装产物 `dist/`。

## 当前上线地址

站点地址为 <https://docs.mtun-xd.wxcircle.top/>，由 `.github/workflows/docs-pages.yml` 自动构建并部署至 GitHub Pages。默认地址 `https://openwrt-mtun-xd.github.io/OpenWrt-MTUN-XD/` 会 301 跳转至该自定义域。

## 自定义域配置

| 项目 | 配置 |
| --- | --- |
| GitHub Pages | Custom domain 设为 `docs.mtun-xd.wxcircle.top` |
| DNS | `CNAME docs.mtun-xd → openwrt-mtun-xd.github.io` |
| Cloudflare | `wxcircle.top` 区域，代理状态为 DNS only |

## 本地构建

```sh
cd docs-site
npm install
npm run docs:build
```

产物位于 `docs-site/.vitepress/dist`。

## 内容维护

| 目录 | 内容 |
| --- | --- |
| `docs-site/guide/` | 安装、升级、卸载、节点导入 |
| `docs-site/config/` | TUN、DNS、分流、80 端口 |
| `docs-site/reference/` | 命令、路径、发布 |
| `docs-site/troubleshooting.md` | 排错 |

修改后重新构建并部署，不要手工修改 `.vitepress/dist`。
