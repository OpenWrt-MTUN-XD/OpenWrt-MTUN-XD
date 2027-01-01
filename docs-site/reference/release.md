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
3. 记录 Git 基线（`main`、`HEAD`、`origin/main`、领先提交数、工作区状态）与历史基线（远端 tags、上一版 Release 规范化六字段、当前 main 的 `dist/latest.txt` 与 `SHA256SUMS`）到 `/tmp`（不进仓库、不弄脏工作区）；历史基线用 `python3 tools/check-release-baseline.py snapshot --prev-tag "$PREV_TAG" --out "$BASE/release-baseline.json"` 生成（`PREV_TAG` 取发布前 `dist/latest.txt`；纯 Python 3 标准库 + git，不依赖 `gh` CLI，Git Bash 与原生 PowerShell 均可运行），基线 JSON 绑定脚本身份 `tool_sha256`（脚本变更后旧基线 `verify` 会失败，需用当前脚本重新 `snapshot`），不再手抄 `gh release view` / 手算正文 SHA / 手写 `diff -u`。
4. 工作区状态硬口径：修改版本/文档尚未提交时仅允许本次预期文件；`chore(release): vX.Y.Z` source release commit 提交后、本地门禁全部执行后（除 `/tmp` 基线文件外）、CI test job 结束后（由 workflow 最后洁净检查保证）、同步 bot `dist: vX.Y.Z` 提交后都必须完全干净。
5. 本地门禁在独立子 shell 中执行（A 类本地跨平台必跑、B 类 Linux / CI 必跑；原生 Windows Git Bash 不作 B 类本地必跑，未执行如实记录并以 CI test 通过为准）；source release commit 提交后、push 前执行发版提交内容核验：`git show --format= --name-only HEAD -- dist` 与 `git diff --name-only origin/main..HEAD -- tools/check-release-baseline.py tests/test_release_baseline.py` 均为空；基线脚本改动必须先作为独立普通修复合入 `main`，不得与正式发版 commit 混提。
6. `git push origin main` 触发 release workflow。

### CI 职责（`.github/workflows/release.yml`）

1. **准备（`prepare` / 查版本）**：从 `python3 build.py version` 取唯一版本号，并查询 `DIST`（`HEAD:dist/latest.txt`）、`HAS_TAG`（`git/ref/tags/v$V`）、`HAS_REL`（`gh release view`）、`CORE_OK`（两个核心包附件齐全）；定义 `LOCKED = HAS_TAG && HAS_REL && CORE_OK`。`force=false`：全新 → `release=true`；仅当 `DIST == v$V` 且 `LOCKED` → `release=false` 跳过；其余半发布或本地抢跑（含 `LOCKED` 但 dist 未同步）→ 直接失败；`force=true`（须用户明确同意）：LOCKED 或全新未进入发布流程 → 直接失败。其余未锁定半发布在写 `release=true` 前还须通过：`HEAD == 远端 main 最新 commit`；若 `HAS_TAG=1`，prepare checkout 使用 `fetch-depth: 0`，解析 tag（annotated tag 递归解引用）到 commit，确认 commit 可读、是 HEAD 祖先、tag 处 `APP_VERSION`/`PKG_VERSION` 行首精确正确、`install.sh` 与 HEAD 一致，并通过严格非 dist 源码树一致性 `git diff --quiet "$TAG_SHA" HEAD -- . ':!dist'`（返回 1 报「tag 对应的非 dist 源码树与当前 HEAD 不一致，不可复现，禁止补发；请递增 patch 发新版本」，返回 >1 同样在 prepare exit 1）；任一失败在 prepare exit 1，不建任何 Release/产物。不要求 tag 必须等于尚未生成的 bot dist commit：正常 `dist: vX.Y.Z` 提交只改 `dist/`，非 dist/ 源码树一致即可保证 `install.sh`、openwrt 包与 generator 构建输入来自同一源码树；字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见手册 §7）。**`LOCKED` 但 `DIST` 不一致出口**（`HAS_TAG=1 && HAS_REL=1 && CORE_OK=1` 且 `DIST != v$V`）：`force=false` 落入半发布失败分支、`force=true` 被「已完整发布」拒绝，二者都在 prepare 失败；这是「已发布制品与 main dist 指针不一致」，不得同版本恢复或强推改写，停下排查 main 历史 / 外部改动后递增新 patch（或经用户单独批准的非发布基础设施排查，但不得改写已发布制品）。`gh` 查询仅把明确 404 当不存在，其他错误显式失败。
2. **测试（`test`）**：自含 `ci.yml` test job 的全部必跑项：生成器单测、kit 冒烟（独立临时目录 `mktemp -d` 下的 `mihomo-deploy`，`KIT_NO_PUBLISH=1`，`trap` 清理，不写死固定路径）、worker 反代白名单、shell/前端语法、core rollback/alive、b1、P1E、apply_net、rootfs 预检与 DoH、发布状态机回归、基线对账回归（`tests/test_release_baseline.py`，离线 mock）、打包自检（`python3 tests/test_package.py --strict`）；另含 YAML/复制完整性、文档一致性、共享锁同步、测试环境自检、兼容模拟、revision 回归、测试后工作区洁净。`--strict` 下任何 `SKIP` 直接失败，`ubuntu-latest`（有 node/sh）必须 0 SKIP；CI→release 必跑项由静态断言同步（同时匹配 `tests/test_*.py`，含基线测试）。
3. **构建（`build-ipk` / `build-apk`）**：并行生成当前版本 IPK 与 APK 并上传 artifact。
4. **已发布检查（`published_check`）**：tag 不存在 → `skip=false`；tag + Release + 两个核心包齐全 → `skip=true`；tag 存在但 Release 缺失或核心包不全时：非 `force` 报错退出，`force=true` 时 `skip=false` 允许补缺；不引导人工创建 tag/Release。
5. **发布（`publish`）**，必须按顺序通过（job 级 <span v-pre>`KIT_OUT: /tmp/mtun-kit-${{ github.run_id }}-${{ github.run_attempt }}/mihomo-deploy`</span>）：
   1. checkout（`fetch-depth: 0`）、setup-bun、下载 ipk/apk artifacts
   2. **本地生成 kit（不发 genkit）**：`generator` 目录下 `KIT_NO_PUBLISH=1`，`rm -rf "$KIT_OUT"` → `bun scripts/make-router-kit.mjs "$KIT_OUT"` → 检查 tar.gz / zip / `generator.sh` 存在；此步不触碰线上 genkit / dist / Release
   3. `python3 build.py kit "$KIT_OUT"` → `python3 build.py dist`
   4. **本地提交前闸门（此时线上零改动）**：`python3 tools/check-dist-consistency.py --version "v$VERSION"`（latest / 首页链接与包文件 / SHA256SUMS 全量 / install.sh 与 generator.sh 同源）→ `python3 tools/check-kit-dist.py "$KIT_OUT" dist "v$VERSION"`
   5. **采集发布前线上基线（genkit 上传前硬门禁）**：`python3 tools/capture-pre-upload-state.py --repo "$GITHUB_REPOSITORY" --tag "v$VERSION" --out "$RUNNER_TEMP/pre-upload-state.json" --expected-main-sha "$SOURCE_SHA" --run-id "$RUN_ID" --run-attempt "$RUN_ATTEMPT" --source-sha "$SOURCE_SHA"`；不加 `--require-complete`（`complete=false` 保留修复现场，且禁止事后使用窗口 A 例外）；把 artifact 名称、run 信息与 `complete` 写入 `$GITHUB_STEP_SUMMARY`
   6. **保存发布前基线 artifact（上传 genkit 前完成）**：`actions/upload-artifact@v4` 上传 <span v-pre>`${{ runner.temp }}/pre-upload-state.json`</span>，artifact 名 <span v-pre>`pre-upload-state-${{ github.run_id }}-${{ github.run_attempt }}`</span>，`if: always()`、`if-no-files-found: error`、保留 90 天；上述两步失败则后续 genkit 上传不执行（窗口 A）
   7. **上传同一批 kit 字节到 genkit**：`generator` 目录下 <span v-pre>`GH_TOKEN=${{ secrets.GENKIT_TOKEN }}`</span>、`KIT_PUBLISH_FROM_OUT=1`，`bun scripts/make-router-kit.mjs "$KIT_OUT"`；只读 OUT 三件原文件（zip / tar.gz / generator.sh 原样 Buffer）调用 `publishKit`，不重打包、不清空 OUT、不写 dist；缺文件或与 `KIT_NO_PUBLISH=1` / `KIT_PUBLISH=1` 冲突时 exit 1 且不发网络请求
   8. **同源闸门（dist ↔ genkit）**：`sh tools/check-kit-sync.sh`；失败即停，尚未提交 dist、尚未建 Release（失败窗口 B）
   9. **提交 dist 和 install.sh**：`git add dist install.sh`；无变化不创建 bot commit 并跳过提交文件断言；有变化则 commit `dist: vX.Y.Z`，断言 `git diff-tree --no-commit-id --name-only -r HEAD` 非空且每行以 `dist/` 开头，再 push；输出 dist commit SHA 与是否新提交到 `GITHUB_ENV`。先提交 dist 再建 Release
   10. **建 GitHub Release**：`build.py release` 前用 `gh api` 记录运行前 tag 是否存在及其 commit SHA（`TAG_WAS_PRESENT_BEFORE`、`TAG_COMMIT_SHA_BEFORE`，annotated tag 解引用；查询 / 解引用非 404 失败即 exit 1）；再 `python3 build.py release` 建 tag / Release（已有 Release 只补缺失附件，不 PATCH 正文/名称、不 DELETE、不重传同名附件）
   11. **制品一致性对账（所有发布，无条件）**：正文 SHA（只核对、不改写）、附件列表、本地包 sha256 记录；`python3 tools/check-release-baseline.py --repo "$GITHUB_REPOSITORY" verify-current --tag "$TAG" --expected-tag-sha "$EXPECTED_TAG_SHA" --packages-dir .`（`--repo` 写在子命令前；tag 运行前不存在时 expected 为当前 HEAD，已存在时为运行前记录的 tag commit SHA；核心包 digest 与 digest 为空时下载实算统一由 `verify-current` 校验）；校验口径：draft 必须为 false；prerelease 必须与版本后缀匹配——正式版为 false（不带 `--allow-prerelease`），按上方规则使用 `-alpha.N` / `-beta.N` / `-rc.N` 的预发布为 true（须显式带 `--allow-prerelease`；CI 按 `VERSION` 是否含 `-` 自动传 `PRE_ARGS`）；成功打印「✔ 当前发布制品校验通过（tag / Release / 核心包 digest）」。Job summary：正常发布 `## 发布制品一致性对账`，force 为 `## 人工授权恢复（force）对账`；正常发布不得写「人工强制重跑」
   12. **CF 线上对账（无条件）**：`python3 tools/check-cf-release.py --version "v$VERSION" --timeout 300 --interval 10`
   13. **CF ↔ genkit 线上同源终验**：`sh tools/check-kit-sync.sh --remote`（`GITHUB_TOKEN`），校验 CF/CDN 三件摘要与 genkit 官方 digest 一致；失败不发 Telegram
   14. Telegram 通知（最后，`continue-on-error: true`）
6. **发布后验收**：`git pull --ff-only` 同步 bot 的 `dist: vX.Y.Z`；确认 CI 的 `制品一致性对账` 步骤（`verify-current`，所有发布执行）与 `CF 线上对账`、`CF ↔ genkit 线上同源终验` 步骤均通过；用 `python3 tools/check-release-baseline.py verify --baseline "$BASE/release-baseline.json" --new-tag vX.Y.Z` 自动核对历史 tag 零变动（精确剔除本次新 tag 的 `refs/tags/<new>` 与 `^{}`）、上一版 Release 六字段（`tag_name` / `published_at` / `draft` / `prerelease` / `body_sha256` / `assets`）零变动、main `latest.txt == vX.Y.Z`、基线版本保留包仍在且哈希不变（成功打印「✔ 历史 tag、上一版 Release 与保留 dist 包对账通过」并 exit 0；未版本化 kit 不参与旧包保留比对，更早回滚版本允许轮换；基线 JSON 绑定 `tool_sha256`，脚本变更后需用当前脚本重新 `snapshot`）。本地 `verify` 只负责历史完整性，不单独检查本次新 tag / Release；完整验收必须同时看到 CI 制品一致性对账、CF 对账与 `--remote` 同源终验通过。核对 dist、Release/tag、CF 与 genkit 同源，并记录 dist commit 与 workflow run。正常新发 tag 由 GitHub 指向本次 bot dist commit（dist: commit 与 source release commit 的非 dist/ 源码树完全一致）；恢复时若 tag 已存在则不移动，记录其完整 commit SHA 并确认已通过 prepare 的非 dist 源码树一致性校验。真机验收按改动范围执行（安装、升级、卸载、包脚本、LuCI 页面、配置工具/配置生成、80 端口路由或运行时行为），未验证项如实注明，不把未执行写成通过。

**发布失败与 `force`：** 失败按窗口区分，完整四行恢复判定见手册 §6.1。**窗口 A**（进入 `上传同一批 kit 字节到 genkit` 步骤之前失败：`test` / build / 本地 kit 生成 / 本地 dist 写入与 `check-dist-consistency` / `check-kit-dist` 等本地闸门，以及 CI `采集发布前线上基线` / `保存发布前基线 artifact` 步骤失败——远端 main SHA 不匹配阻断也在此列）主仓库 dist、CF、tag、Release、genkit 均无线上改动，修复后同一版本 `force=false` 正常触发即可。**窗口 B** 自 genkit 上传操作开始起计算：`publishKit` 先删旧附件再逐个上传，因此 `上传同一批 kit 字节到 genkit` 步骤的上传命令本身失败、超时、部分上传或结果不明，以及随后 `同源闸门（dist ↔ genkit）` / 提交 dist / 建 Release / 制品一致性对账 / CF 对账 / `--remote` 终验任一失败，一律进入窗口 B；仅当本次 CI run 的 `pre-upload-state-<run_id>-<run_attempt>` artifact `complete=true`，且失败后只读复测与 artifact 逐项一致、当前实时远端 main SHA 仍等于基线 `main_dist.commit_sha` 时，才可按窗口 A 入口处理，否则按窗口 B；原始失败窗口仍记 B；本地 `pre-upload-state.json` 仅供 §8 记录，窗口 B 例外只以 CI artifact 判定。窗口 B 立即停止回报，记录 run ID、批次标识与各线上对象状态/摘要；严禁手工上传 genkit、手改 dist、手工建 Release、改 tag 或「Re-run failed jobs」。恢复按手册 §6.1 矩阵：`DIST != v$VERSION` 且 `HAS_TAG=0` 且 `HAS_REL=0` 的纯 genkit 先行变更经用户确认走 `force=false` 正常流程（此状态 `force=true` 会被 `prepare` 判全新未发布而拒绝）；未锁定半发布须用户明确同意后 `force=true` 并通过 `prepare` / `published_check` 校验；`LOCKED` 且 `DIST == v$VERSION` 仅 CF/`--remote` 未过时只读复查；`LOCKED` 但 `DIST != v$VERSION` 在 `prepare` 两个入口都失败，只能排查后递增新 patch。恢复必须完成同批 genkit / dist 核对、Release 制品对账、CF 对账与 `--remote` 终验才算完成。已发布 tag/Release 永不改写。仅尚未锁定的半发布状态可在用户明确同意后使用 `force=true`，只补缺、不覆盖；已完整发布禁止 `force=true`；全新未进入发布流程（`DIST != v$VERSION` 且 `HAS_TAG=0` 且 `HAS_REL=0`）同样禁止 `force=true`，经用户确认走 `force=false` 正常流程即可；**`LOCKED` 但 `DIST` 不一致**（已发布制品与 main dist 指针不一致）时 `force=true` 与 `force=false` 均在 `prepare` 失败：不得同版本恢复或强推改写 dist/tag/Release，停下排查 main 历史 / 外部改动后递增新 patch 发布（或经用户单独批准的非发布基础设施排查，但不得改写已发布制品）。已有 tag 的恢复必须在 `prepare` 通过 `HEAD == 远端 main`、tag 祖先/版本/`install.sh` 与非 dist 源码树一致性（`git diff --quiet "$TAG_SHA" HEAD -- . ':!dist'`）校验，不合格在创建任何 Release/产物前直接失败（不要求 tag 等于尚未生成的 bot dist commit）。CF 对账或 `--remote` 终验失败但 Release/tag/核心包已齐时，不用 force，也不要在 GitHub 页面用「Re-run failed jobs」重跑整个 publish；改用只读 `python3 tools/check-cf-release.py --version vX.Y.Z --timeout 300 --interval 10` 与 `sh tools/check-kit-sync.sh --remote` 复查并排查 CF 缓存/回源，制品有错则发新 patch。`release.yml` 使用 `concurrency.group: release-main`、`cancel-in-progress: false`，同一时刻只跑一个发布流程；运行中的 Release workflow 禁止手动 Cancel（GitHub 页面或 `gh run cancel`），确需中止须先获用户明确同意并记录状态。GitHub 同一 `concurrency.group` 最多同时存在 1 个运行中任务与 1 个排队任务；新 push 可能替换尚未开始运行的排队任务（不会替换正在运行的任务）；禁止上一个正式发版未完成前推送下一个 source release commit 或连续堆积发版提交；若排队任务被替换，必须核对最终实际执行的 commit SHA 并在发布记录中写明；自基线采集 / source release 推送起至发布完成或明确失败前，禁止推无关提交或手动运行 Firmware Release Asset（会 --clobber 写目标 Release 附件）/ 滚动 kit 等改动线上 Release、genkit 或 dist 的任务（冻结规则，CI 另以 pre-upload 门禁对账远端 main SHA == source commit）。详见手册第 6 节。

**滚动 kit 不属于正式发版：** 本地 `make-router-kit` / `build.py kit` 只允许写入临时 OUT 验证（如 `$(mktemp -d)/mihomo-deploy`），禁止单独提交半更新 `dist/index.html` / `SHA256SUMS`。滚动 genkit + dist 必须单独获得用户授权：同一受控批次（记录批次标识，主仓库可用 workflow run ID 或自定义批次号）内先后完成 genkit 与 dist 全量更新并逐项对账；跨仓库不具备技术上的绝对原子事务，任一侧失败或未完成对账均不得宣布完成，必须保留批次标识、已完成步骤与恢复记录。滚动 kit 只遵守窗口 B 的停止、禁手工补件与批次记录原则，不套用正式发版 §6.1 `LOCKED` / `force` 恢复表；当前仓库无滚动 kit 专用自动发布/恢复入口，半完成时停止回报，禁止临时手工上传 genkit 或手改/提交 `dist/` 拼凑恢复，须走正式 CI 发版链路恢复（当前正式版已 `LOCKED` 时递增新 patch）。`tag` 固定正式版本的源码输入（非 dist 源码树）；字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见手册 §7）；滚动 kit 仍不随旧 tag 冻结。详见手册第 7 节。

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

基础安装包：

- `luci-app-mtun-xd-<版本>.apk`
- `luci-app-mtun-xd_<版本>_all.ipk`

固件 SDK 工作流（Firmware Release Asset）可能在 Release 发布后另行追加以下 `-r1` 固件包，**不替换上面的基础包**：

- `luci-app-mtun-xd-<版本>-r1.apk`（SDK 25.12 / apk 固件）
- `luci-app-mtun-xd_<版本>-r1_all.ipk`（SDK 24.10 / opkg 固件）

安装时校验 `SHA256SUMS` 或 GitHub Release 的官方 digest。

## 下载顺序

1. Cloudflare 上的 `dist/`
2. GitHub Release 或镜像兜底

Cloudflare 部署期间可能短暂回退至 GitHub，属设计内的容错，不视为故障。

## 本地发布前门禁

以下命令在仓库根执行；进入子目录必须用子 shell，避免改变后续命令的工作目录。完整列表、A/B 勾选标准与本地记录口径见 [RELEASE-CHECKLIST.md](https://github.com/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/blob/main/docs/RELEASE-CHECKLIST.md) 第 2 节。手册将门禁分为两类：

**A. 本地跨平台必跑**（本机具备 Bun / Node / Python / sh 即可执行；除列出的信息项外无 SKIP 例外）：

```sh
( set -euo pipefail
# A. 本地跨平台必跑（独立子 shell）

(cd generator && bun test tests/unit)
OUT="$(mktemp -d)/mihomo-deploy"
trap 'rm -rf "$(dirname "$OUT")"' EXIT
(cd generator && KIT_NO_PUBLISH=1 bun scripts/make-router-kit.mjs "$OUT" && test -f "$OUT/mihomo-deploy.tar.gz" && test -f "$OUT/mihomo-deploy.zip")
node worker/test.mjs
python3 tests/test_package.py --strict
sh tests/test_compat_env.sh
sh tests/test_apply_revision.sh
sh tests/test_apply_net.sh
python3 tests/test_release_gates.py
python3 tests/test_release_baseline.py
sh tools/check-shell.sh          # 含全部 shell 的 sh -n；缺 ShellCheck 时脚本内降级并注明，不算整组未执行
node --check package/www/luci-static/resources/mtun-xd/common.js
node --check package/www/luci-static/resources/view/mtun-xd/panel.js
node --check package/www/luci-static/resources/view/mtun-xd/generator.js
node --check package/www/luci-static/resources/view/mtun-xd/upgrade.js
node tools/check-yaml-tokens.mjs
node tools/check-copy-integrity.mjs
node tools/check-docs-consistency.mjs
python3 tools/sync-lock.py --check
sh tools/check-test-env.sh
git diff --check
git status --short
[ -z "$(git status --porcelain)" ]
)
```

**B. Linux / CI 环境必跑**（全部由 `ci.yml` / `release.yml` 的 `test` job 在 `ubuntu-latest` 强制执行，**CI 未全过一律禁止发版**；本地仅在 Linux / WSL（含真实 `python3` 与所需工具）或有 Docker 的环境执行；原生 Windows Git Bash 不作本地必跑）：

```sh
( set -euo pipefail
# B. Linux / CI 环境必跑（独立子 shell；原生 Windows Git Bash 不作本地必跑）

sh generator/tests/cgi/subscription.test.sh
sh tests/test_core_rollback.sh
sh tests/test_core_alive.sh
sh tests/test_b1_fixes.sh
sh tests/test_p1e_c4_tls.sh
sh tests/test_p1_doh_validate.sh

# P1-0 环境预检与 P1-0 DoH 校验（有 Docker 的本机或 Linux CI）
docker run --rm openwrt/rootfs:x86_64-24.10.8 \
  sh -c 'command -v jsonfilter && command -v wc && command -v awk && echo ENV_OK'
docker run --rm -v "$PWD":/w -w /w openwrt/rootfs:x86_64-24.10.8 \
  sh -c 'cd /w && sh tests/test_p1_doh_validate.sh'
)
```

**发版提交内容核验（source release commit 提交后、push 前执行）**

```sh
( set -euo pipefail

test -z "$(git show --format= --name-only HEAD -- dist)"
test -z "$(git diff --name-only origin/main..HEAD -- tools/check-release-baseline.py tests/test_release_baseline.py)"
)
```

**必跑与信息项口径（A/B 边界）：** A 类本地跨平台必跑；仅 `sh tools/check-test-env.sh`（环境说明项）与 `P1E_NET!=1` 时的抓包子用例是手册明确列出的信息项，除这两项外 A 类测试不得跳过或未执行。`sh tools/check-shell.sh` 在缺少 ShellCheck 时由脚本内降级为 `sh -n` 并注明，不算整组未执行。`--strict` 下任何 `SKIP:` 直接失败，通过标准为完整全部项（以 `--strict` 退出码 0 且 0 SKIP 为准），不写死项数。B 类全部由 CI test job 在 `ubuntu-latest` 强制执行，**CI 未全过一律禁止发版**；本地仅在 Linux / WSL（含真实 `python3` 与所需工具）或有 Docker 的环境执行，原生 Windows Git Bash 不作本地必跑（实测 `subscription.test.sh` 与 `test_p1e_c4_tls.sh` 会因 WindowsApps `python3` 占位 stub 启动失败）。本地未执行时写「B 类 Linux 套件未在本地执行，以 CI test 通过为准」（rootfs Docker 未执行时一并如实注明「本地未执行 rootfs Docker」），不得写成已通过，也不得用手工临时 `python3` shim 拼凑结果代替正式 CI。**本地 A 类通过不代替 CI，CI 通过不代替第 5.4 节真机验收。**

A 块末尾 `[ -z "$(git status --porcelain)" ]` 要求工作区完全干净（脏工作区非零退出），应在 source release commit 提交后执行；A/B 与内容核验块均为独立子 shell，`set -euo pipefail` 与临时变量不污染终端。基线脚本 `tools/check-release-baseline.py` / `tests/test_release_baseline.py` 的改动必须先作为独立普通修复合入 `main`，不得与正式发版 commit 混提。Windows 本地先设 `$env:SUITE_DESKTOP=$env:TEMP` 并用 `py -3` 替代 `python3`；A 类可跨平台执行，B 类不作本地必跑，最终以 Linux CI 与 Release workflow 结果为准。本地只做校验，不运行 `build.py kit` / `build.py dist` / `build.py release` 写仓库 `dist/`，不手动建 tag/Release；kit 冒烟只写独立临时 OUT（`mktemp -d` 下的 `mihomo-deploy`），不写仓库 `dist/`。
