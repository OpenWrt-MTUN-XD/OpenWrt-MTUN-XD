# 发布与校验

本文说明版本规范、发布链路、本地与 CI 职责边界及验收要点。

**完整发版执行步骤、命令、闸门与失败处理以 [docs/RELEASE-CHECKLIST.md](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/blob/main/docs/RELEASE-CHECKLIST.md) 为唯一权威手册。** 本文只做版本规范与架构摘要；如与手册冲突，以手册为准。

## 版本规范

MTUN-XD 自首个 SemVer 版本起采用 [Semantic Versioning 2.0.0](https://semver.org/lang/zh-CN/)。**MTUN-XD 套件与配置工具共用一个版本号**，配置工具不再单独设版本；内核与 MetaCubeXD 面板仍由各自上游独立演进。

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

### APK 预发布版本映射

apk-tools 不接受 SemVer 的 `-` 预发布写法，APK 包内部版本按以下方式映射；文件名、Git tag、GitHub Release 与 `dist/latest.txt` 仍使用 SemVer：

| SemVer（tag / 文件名 / latest.txt） | APK 包内部版本 |
| --- | --- |
| `1.0.0-alpha.1` | `1.0.0_alpha1` |
| `1.0.0-beta.1` | `1.0.0_beta1` |
| `1.0.0-rc.1` | `1.0.0_rc1` |

安装器、`mtun-xd status` 与维护中心读取 APK 包版本时会映射回 SemVer 再比较；IPK 的 `Version` 字段直接使用 SemVer。APK 仅支持 `-alpha.N`、`-beta.N`、`-rc.N` 这三种预发布标识，其他 SemVer 预发布写法会在构建 APK 时直接报错。以上映射用于 `build.py` 发布的独立 APK；OpenWrt 固件集成编译（`openwrt/Makefile`）沿用 `PKG_VERSION`，预发布版本需按目标 SDK 的包版本语法单独验证。

### 版本规则

- 版本号唯一来源是 `generator/app/state.js` 的 `APP_VERSION`；`openwrt/Makefile` 的 `PKG_VERSION` 去掉前导 `v` 后必须与之一致。
- 配置工具不单独设版本号：配置工具状态栏、`mtun-xd status` 的 `MTUN-XD` 行、维护中心与 GitHub Release 都使用同一个 MTUN-XD 版本。
- 正式版本号不包含日期；构建日期、提交 SHA 与版本号分开记录。
- 发布版本不使用 `+build metadata`：`APP_VERSION` 含 `+` 时构建会直接拒绝；版本比较代码仍会忽略外部输入里的 `+...`。
- 只有用户明确说「发」才更新版本号；已发布的 Git tag、GitHub Release 永不覆盖或修改；已发布版本有问题必须发布新 patch。
- 历史日期格式的 tag 已清理，不再发布；仍安装旧日期格式版本的用户需手动执行一次 `install.sh` 升级到当前最新版本（见下方迁移说明）。
- 预发布版本用于开发与公开测试，在 GitHub Release 上标记为 pre-release，不作为正式稳定版。

## 发布链路

完整步骤见 [docs/RELEASE-CHECKLIST.md](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/blob/main/docs/RELEASE-CHECKLIST.md)。摘要如下。

### 改动与发版节奏

改动前先完成影响面评估（调用链、同源位置、边界场景、验证清单）；发布节奏如下：

- 修复与优化先合入 `main`，默认只改源码、测试与文档，不改 `APP_VERSION` / `PKG_VERSION`；同一问题链（缺陷、语义、默认值、文案、测试、文档）收口后，由用户明确说「发」再统一发版
- 发版前对照上一 tag 审查全部用户可感知变更，核对它们是否已写入 `CHANGELOG.md`
- 缺陷修复至少补一项可执行回归断言；流程、口径或文案规则问题同步补进文档或检查脚本，避免重复踩坑
- 线上紧急缺陷仅在用户明确要求时可提前发版；其余不得按单条修复连续发版

### 本地职责

1. 按 SemVer 选择版本，更新 `APP_VERSION`、`PKG_VERSION`、`CHANGELOG.md`、README/docs 中的版本或测试计数。
2. 在同一 source release commit 中提交源码、文档与测试；**不包含 `dist/`**，**不建 tag、不建 Release、不传附件**。
3. 记录 Git 基线（`main`、`HEAD`、`origin/main`、工作区状态）与历史基线（全量 tag→SHA、上一正式 Release 正文 SHA/资产 digest、dist 快照）到 `/tmp`（不进仓库）；完成本地发布前门禁（见下方）。
4. `git push origin main` 触发 release workflow。

### CI 职责（`.github/workflows/release.yml`）

1. **准备（`prepare` / 查版本）**：从 `python3 build.py version` 取唯一版本号，并查询 `DIST`（`HEAD:dist/latest.txt`）、`HAS_TAG`（`git/ref/tags/v$V`）、`HAS_REL`（`gh release view`）、`CORE_OK`（两个核心包附件齐全）；定义 `LOCKED = HAS_TAG && HAS_REL && CORE_OK`。`force=false`：全新 → `release=true`；仅当 `DIST == v$V` 且 `LOCKED` → `release=false` 跳过；其余半发布或本地抢跑（含 `LOCKED` 但 dist 未同步）→ 直接失败；`force=true`（须用户明确同意）：LOCKED 或全新未进入发布流程 → 直接失败。其余未锁定半发布在写 `release=true` 前还须通过：`HEAD == 远端 main 最新 commit`；若 `HAS_TAG=1`，prepare checkout 使用 `fetch-depth: 0`，解析 tag（annotated tag 递归解引用）到 commit，确认 commit 可读、是 HEAD 祖先、tag 处 `APP_VERSION`/`PKG_VERSION` 行首精确正确且 `install.sh` 与 HEAD 一致；任一失败在 prepare exit 1，不建任何 Release/产物。`gh` 查询仅把明确 404 当不存在，其他错误显式失败。
2. **测试（`test`）**：自含 `ci.yml` test job 的全部必跑项：生成器单测、kit 冒烟、worker 反代白名单、shell/前端语法、core rollback/alive、b1、P1E、rootfs 预检与 DoH、发布状态机回归、打包自检；另含 YAML/复制完整性、文档一致性、共享锁同步、测试环境自检、兼容模拟、revision/apply-net 回归、测试后工作区洁净。`test_package.py` 出现 `SKIP:` 不得算通过；CI→release 必跑项由静态断言同步。
3. **构建（`build-ipk` / `build-apk`）**：并行生成当前版本 IPK 与 APK 并上传 artifact。
4. **已发布检查（`published_check`）**：tag 不存在 → `skip=false`；tag + Release + 两个核心包齐全 → `skip=true`；tag 存在但 Release 缺失或核心包不全时：非 `force` 报错退出，`force=true` 时 `skip=false` 允许补缺；不引导人工创建 tag/Release。
5. **发布（`publish`）**，必须按顺序通过：
   1. `make-router-kit`（`KIT_PUBLISH=1`，并发发布 genkit）
   2. `python3 build.py kit /tmp/mihomo-deploy`
   3. `python3 build.py dist`
   4. **dist 自洽硬闸门**：`python3 tools/check-dist-consistency.py --version "v$VERSION"`（latest / 首页链接与包文件 / SHA256SUMS 全量 / install.sh 与 generator.sh 同源）
   5. **kit 源码同步闸门**：`python3 tools/check-kit-dist.py /tmp/mihomo-deploy dist "v$VERSION"`
   6. **同源闸门**：`sh tools/check-kit-sync.sh`（dist ↔ genkit）
   7. bot 提交 `dist: vX.Y.Z`（含 dist 与 install.sh）——这是与 source release commit 分开的**第二次提交**
   8. `python3 build.py release`：建 tag `vX.Y.Z` 与 GitHub Release `MTUN-XD vX.Y.Z`；Release 已存在时只补缺失附件，不 PATCH 正文/名称、不 DELETE、不重传同名附件
   9. `force` 专属：正文 SHA（只核对）、附件列表、核心包 SHA-256 与 GitHub asset digest（空则下载实算）对账；已有同名附件摘要不一致失败
   10. **CF 线上对账（无条件）**：`python3 tools/check-cf-release.py --version "v$VERSION" --timeout 300 --interval 10`，轮询 `latest.txt`、`SHA256SUMS`、全部 SemVer 核心包与 `install.sh`
   11. Telegram 通知
6. **发布后验收**：`git pull --ff-only` 同步 bot 的 `dist: vX.Y.Z`；核对 dist、Release/tag、旧版本未变、CF 与 genkit 同源，并记录 dist commit 与 workflow run。真机验收按改动范围执行（安装、升级、卸载、包脚本、LuCI 页面、配置工具/配置生成、80 端口路由或运行时行为），未验证项如实注明，不把未执行写成通过。

**发布失败与 `force`：** 第 5 步 4–6 任一闸门失败时不得提交 dist、不得建 Release；已发布 tag/Release 永不改写。仅尚未锁定的半发布状态（tag + Release + 两个核心包未齐全）可在用户明确同意后使用 `workflow_dispatch(force=true)`，只补缺、不覆盖；已完整发布版本会在 `prepare` 直接拒绝 `force=true`，只能发新 patch；全新未进入发布流程也禁止 `force=true`。已有 tag 的恢复必须在 `prepare` 通过 `HEAD == 远端 main`、tag 祖先/版本/`install.sh` 校验，不合格在创建任何 Release/产物前直接失败。CF 对账失败但 Release/tag/核心包已齐时，不用 force，也不要在 GitHub 页面用「Re-run failed jobs」重跑整个 publish；改用只读 `python3 tools/check-cf-release.py --version vX.Y.Z --timeout 300 --interval 10` 复查并排查 CF 缓存/回源，制品有错则发新 patch。`release.yml` 使用 `concurrency.group: release-main`、`cancel-in-progress: false`，同一时刻只跑一个发布流程；运行中的 Release workflow 禁止手动 Cancel（GitHub 页面或 `gh run cancel`），确需中止须先获用户明确同意并记录状态。详见手册第 6 节。

**滚动 kit 不属于正式发版：** 本地 `make-router-kit` / `build.py kit` 只允许写入临时 OUT 验证，禁止单独提交半更新 `dist/index.html` / `SHA256SUMS`；滚动 genkit + dist 必须单独获得用户授权并同批原子更新。详见手册第 7 节。

### 发布说明格式

CHANGELOG 与 Release 正文使用同一套分组；历史已发布段落保持原样，不再改写，后续新版本按本格式书写。

- 使用分组 `### 新增` / `### 优化` / `### 修复` / `### 兼容性`，严格按此顺序排列；没有内容的分组不显示
- 每条只写一个用户能感知的变更，一句话写完；使用简体中文、中文标点，列表末尾不加句号
- 禁止写内部变量名、测试过程、提交过程或开发自述；确实需要的技术名词用反引号标出并尽量少用
- 只记录相对上一正式版本的实际变化，不写内部开发过程、测试过程及未合并的修改
- Release 正文不使用 emoji；小节标题固定为 `## 更新内容`、`## 版本与安装包`，由 `build.py` 的 `release_body()` 生成
- `## 更新内容` 下嵌入本版 CHANGELOG；`## 版本与安装包` 下保留 `**版本**：`vX.Y.Z`` 与安装包表（表头 `| 安装包 | 版本 | 适用场景 |`）

示例：

````markdown
## 更新内容

### 新增

- 配置生成器新增 MTU / IPv6 只读建议

### 优化

- MTU / IPv6 建议按动作与当前状态分色显示，便于快速辨认

### 修复

- 修复未导入节点时仍显示 MTU / IPv6 建议的问题

## 版本与安装包

**版本**：`vX.Y.Z`

| 安装包 | 版本 | 适用场景 |
| --- | --- | --- |
| APK | `X.Y.Z` | 手动安装（apk 固件） |
| IPK | `X.Y.Z` | 手动安装（opkg 固件） |
````

### 历史记录与清理

- **tag、Release 与附件永久保留**：不删除、不覆盖、不改名。删除 Release 会连带删除说明与安装包，旧下载和回滚入口失效，且 tag 仍留在仓库中，不能达到净化效果。
- **CHANGELOG 历史段落不改写**：已发布版本的历史记录保持原样，新版本按当前格式书写。
- **Actions 运行记录不属于发布资产，可定期清理**：只删除已完成且早于「当前正式版本与上一正式版本」的运行；当前版本与上一版的发布/构建运行保留；`queued` / `in_progress` 运行不得删除。
- **清理前先记录**当前版本的 tag、dist commit、Release URL 与 workflow run ID；清理运行不影响 tag、Release、附件、dist 与 CF，且清理记录不能替代 tag/Release/dist/CF 对账。
- **本次首次清理口径**：保留 v1.2.0 及之后的相关运行，v1.2.0 之前的已完成运行可清理。
- **不保留临时发布分支或 draft Release**；正式发布只以已发布的 tag、Release 与 dist 为准。

安全操作顺序：先用 `gh run list --status completed` 查看待清理记录，核对 run ID、workflow、分支与时间，确认只命中上一正式版本之前的已完成运行后，再逐个 `gh run delete <run-id>`；`queued` / `in_progress` 一律保留；不在 CI 中自动删除记录。

```sh
gh run list --status completed
# 逐条核对后逐个删除，禁止批量盲删
gh run delete <run-id>
```

### 旧日期版本迁移

- 旧日期格式版本的维护中心仍是旧代码，不会自动提示升级；用户需手动重新执行一次 `install.sh` 升级到当前最新版本
- opkg 按自身版本顺序会把旧日期格式版本判为高于首个 SemVer 版本，普通 `opkg install` 会打印 `Not downgrading ...` 并跳过安装
- 安装器仅在「当前是旧日期格式、目标是 SemVer 版本」的首次迁移中给 `opkg install` 加 `--force-downgrade`；opkg 仍走升级路径，旧包 `prerm` 收到 `upgrade <新版本>`
- apk 的本地包安装天然允许降级（实测输出 `Downgrading ...`），首次迁移走普通 `apk add`，不叠加 `--force-reinstall`
- 安装完成后立即校验实际包版本；未达到目标版本就失败停止，不继续 setup，避免留下「旧套件 + 新配置工具」的半更新状态
- 从首个 SemVer 版本起，维护中心按 SemVer 规则比较版本与预发布

## 资产

- `luci-app-mtun-xd-<版本>.apk`
- `luci-app-mtun-xd_<版本>_all.ipk`

安装时校验 `SHA256SUMS` 或 GitHub Release 的官方 digest。

## 下载顺序

1. Cloudflare 上的 `dist/`
2. GitHub Release 或镜像兜底

Cloudflare 部署期间可能短暂回退至 GitHub，属设计内的容错，不视为故障。

## 本地发布前门禁

以下命令在仓库根执行；进入子目录必须用子 shell，避免改变后续命令的工作目录。完整列表与勾选标准见 [RELEASE-CHECKLIST.md](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/blob/main/docs/RELEASE-CHECKLIST.md) 第 2 节。

```sh
(cd generator && bun test tests/unit)
python3 tests/test_package.py
sh tests/test_compat_env.sh
sh tests/test_apply_revision.sh
sh tools/check-shell.sh
node tools/check-yaml-tokens.mjs
node tools/check-copy-integrity.mjs
node tools/check-docs-consistency.mjs
python3 tools/sync-lock.py --check
sh tools/check-test-env.sh
git diff --check
git status --short
```

Windows 本地先设 `$env:SUITE_DESKTOP=$env:TEMP` 并用 `py -3` 替代 `python3`；最终以 Linux CI 与 Release workflow 结果为准。本地只做校验，不运行 `build.py kit` / `build.py dist` / `build.py release` 写仓库 `dist/`，不手动建 tag/Release。
