# 发布与校验

本文说明发布链路、产物构成与发布前检查。

## 发布链路

```text
APP_VERSION / PKG_VERSION 更新
→ release workflow
→ 测试
→ 造 apk / ipk
→ 生成 dist/
→ 发布 GitHub Release
→ 部署 Cloudflare 静态资产
```

## 资产

```text
luci-app-mtun-xd-<版本>.apk
luci-app-mtun-xd_<版本>_all.ipk
```

安装时校验 `SHA256SUMS` 或 GitHub Release 的官方 digest。

## 下载顺序

```text
CF dist/ 优先
→ GitHub Release / 镜像兜底
```

CF 正在部署时可能短暂回退 GitHub；属设计内的容错，不视为故障。

## 发布前检查

以下命令需 bun ≥ 1.1（见 `generator/package.json` 的 `engines`）。

```sh
python tests/test_package.py
cd generator && bun test tests/unit
bun scripts/make-router-kit.mjs /tmp/mihomo-deploy
sh tools/check-shell.sh
git diff --check
```

发布相关改动以仓库 CI 和 Release 工作流结果为准。
