# 发布与校验

本文说明版本规范、发布链路、产物构成与发布前检查。

## 版本规范

MTUN-XD 自 `v1.0.0` 起采用 [Semantic Versioning 2.0.0](https://semver.org/lang/zh-CN/)。**MTUN-XD 套件与配置工具共用一个版本号**，配置工具不再单独设版本；内核与 MetaCubeXD 面板仍由各自上游独立演进。

### 格式

- Git tag、GitHub Release、界面显示：`vMAJOR.MINOR.PATCH`，例如 `v1.0.0`
- 程序内部版本、包版本：`MAJOR.MINOR.PATCH`，例如 `1.0.0`
- GitHub Release 标题：`MTUN-XD v1.0.0`
- 开发测试使用预发布标识：`v1.1.0-alpha.1` → `v1.1.0-beta.1` → `v1.1.0-rc.1` → `v1.1.0`；同一核心版本的预发布低于正式版。

| 部分 | 含义 | 何时递增 |
| --- | --- | --- |
| Major | 主版本 | 不兼容的重大变更、架构调整 |
| Minor | 次版本 | 向后兼容的新增功能 |
| Patch | 修订版本 | Bug 修复、优化 |

### 版本规则

- 版本号唯一来源是 `generator/app/state.js` 的 `APP_VERSION`；`openwrt/Makefile` 的 `PKG_VERSION` 去掉前导 `v` 后必须与之一致。
- 配置工具不单独设版本号：配置工具状态栏、`mtun-xd status` 的 `MTUN-XD` 行、维护中心与 GitHub Release 都使用同一个 MTUN-XD 版本。
- 正式版本号不包含日期；构建日期、提交 SHA 与版本号分开记录。
- 已发布的 Git tag 永不覆盖、不修改；有问题就发布新版本。
- 历史日期版本（如 `v2027.01.28`）保留原 tag 不动；从旧版本升级到首个 SemVer 版本时，维护中心会正常提示更新。
- 预发布版本用于开发与公开测试，在 GitHub Release 上标记为 pre-release，不作为正式稳定版。

## 发布链路

1. 更新 `APP_VERSION` 与 `PKG_VERSION`（按 SemVer 选择主/次/修订版本）
2. 更新 `CHANGELOG.md` 对应版本段落
3. 触发 release workflow
4. 执行测试
5. 构建 apk / ipk
6. 生成 `dist/`
7. 发布 GitHub Release（标题 `MTUN-XD v<版本>`）
8. 部署 Cloudflare 静态资产

`dist/latest.txt` 与 GitHub Release 必须同时到位才算「发过」。若 `dist/` 已提交到 `v<版本>` 而 Release 还没建，push 触发的发布会判定为本地抢跑并直接失败（避免 Release 与包内容脱钩）；确需补发时，用 `workflow_dispatch` 传 `force=true` 重跑一次。

**已发布的 tag 不覆盖、不修改。** 重新发布只允许对尚未成功发完的同一版本做补齐；已经对外发布的版本如需修复，必须递增版本号并发布新版本。

### 发布说明格式

- 每条以粗体分类开头：**功能优化**、**界面优化**、**文案优化**、**问题修复**、**性能优化**、**兼容性调整**、**安全加固**
- 按上述顺序排列；没有实际变更的分类不显示
- 每条只描述一个主要变更；使用简体中文、中文标点，列表末尾不加句号
- 只记录相对上一正式版本的实际变化，不写内部开发过程、测试过程及未合并的修改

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
