# 部署本文档

本文档站是独立 VitePress 站点，不放进安装产物 `dist/`。

## 当前上线地址

```text
https://openwrt-mtun-xd.github.io/OpenWrt-MTUN-XD/
```

由 `.github/workflows/docs-pages.yml` 自动构建并部署到 GitHub Pages。

## 自定义域

目标：

```text
https://docs.mtun-xd.wxcircle.top
```

需要两条记录：

```text
GitHub Pages → Custom domain → docs.mtun-xd.wxcircle.top
DNS → CNAME docs → openwrt-mtun-xd.github.io
```

DNS 配好后 GitHub Pages 会签发证书。

## 本地构建

```sh
cd docs-site
npm install
npm run docs:build
```

产物：

```text
docs-site/.vitepress/dist
```

## Cloudflare Pages

新建 Pages 项目：

```text
项目名：mtun-xd-docs
构建命令：npm run docs:build
输出目录：.vitepress/dist
根目录：docs-site
```

绑定自定义域：

```text
docs.mtun-xd.wxcircle.top
```

也可以把 `docs-site/.vitepress/dist` 作为静态目录，用 Wrangler 部署到独立 Worker：

```sh
npx wrangler pages deploy docs-site/.vitepress/dist --project-name mtun-xd-docs
```

## 内容维护

```text
docs-site/guide/        安装、升级、卸载、订阅
docs-site/config/       TUN、DNS、分流、80
docs-site/reference/    命令、路径、发布
docs-site/troubleshooting.md
```

修改后重新构建并部署；不要手工修改 `.vitepress/dist`。
