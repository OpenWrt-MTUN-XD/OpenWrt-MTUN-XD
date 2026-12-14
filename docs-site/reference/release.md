# 发布与校验

本文说明发布链路、产物构成与发布前检查。

## 发布链路

1. 更新 `APP_VERSION` 与 `PKG_VERSION`
2. 触发 release workflow
3. 执行测试
4. 构建 apk / ipk
5. 生成 `dist/`
6. 发布 GitHub Release
7. 部署 Cloudflare 静态资产

`dist/latest.txt` 与 GitHub Release 必须同时到位才算「发过」。若 `dist/` 已提交到 `v<版本>` 而 Release 还没建，push 触发的发布会判定为本地抢跑并直接失败（避免 Release 与包内容脱钩）；确需补发时，用 `workflow_dispatch` 传 `force=true` 重跑一次。

## 资产

- `luci-app-mtun-xd-<版本>.apk`
- `luci-app-mtun-xd_<版本>_all.ipk`

安装时校验 `SHA256SUMS` 或 GitHub Release 的官方 digest。

## 下载顺序

1. Cloudflare 上的 `dist/`
2. GitHub Release 或镜像兜底

Cloudflare 部署期间可能短暂回退至 GitHub，属设计内的容错，不视为故障。

## 发布前检查

以下命令要求 bun ≥ 1.1（见 `generator/package.json` 的 `engines`）。

```sh
python tests/test_package.py
cd generator && bun test tests/unit
bun scripts/make-router-kit.mjs /tmp/mihomo-deploy
sh tools/check-shell.sh
git diff --check
```

发布相关改动以仓库 CI 与 Release 工作流结果为准。
