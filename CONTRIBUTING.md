# 贡献指南

感谢你愿意参与 MTUN-XD（墨枢云境）。这个项目面向 OpenWrt / iStoreOS 上的 Mihomo
管理，改动会直接跑在别人家的路由器上，所以对「可回滚」「不破坏现有配置」的要求比一般项目高。

---

## 先看这几份

| 文件 | 说明 |
| --- | --- |
| `README.md` | 安装、功能、推荐环境 |
| `AGENTS.md` | 仓库级约定：目录职责、修改纪律、80 端口规则、发布流程 |
| `docs/RELEASE-CHECKLIST.md` | **唯一权威发版执行手册**：版本同步、门禁、workflow、验收与失败处理 |
| `TRADEMARK.md` | 发布渠道与品牌使用声明 |
| `CHANGELOG.md` | 每个版本改了什么 |

**改动前请先读 `AGENTS.md`**，里面的约定（例如「安装/升级不得覆盖 `config.yaml`」）不是建议，是硬约束。

---

## 提交信息

提交信息用英文，遵循 Conventional Commits：

```
fix(upgrade): keep running state when core version is unreadable
docs: add offline installation steps
ci(release): notify Telegram after publishing
```

- 祈使句，首字母小写，不超过 72 字符；
- 一个提交只做一件事；
- `CHANGELOG.md`、README 和界面文案保持中文，提交信息与 PR 标题用英文。

---

## 环境准备

```sh
# 生成器单测（需要 Bun）
(cd generator && bun test tests/unit)

# 打包 + 可复现性 + 安装脚本自检（需要 Python 3.8+；发版门禁：--strict，任何 SKIP 直接失败；完整全部项且 0 SKIP 才算通过）
python tests/test_package.py --strict

# Shell 语法
sh -n install.sh
sh -n package/usr/sbin/mtun-xd

# 精简 BusyBox / 缺 applet 模拟回归（无需实体机）
sh tests/test_compat_env.sh

# 载入配置 revision 乐观锁与写锁回归（临时 BASE，不碰 /etc/mihomo）
sh tests/test_apply_revision.sh

# apply_net 并发回归
sh tests/test_apply_net.sh

# 发布状态机与发布基线 / verify-current 离线回归（不访问真实 GitHub）
python tests/test_release_gates.py
python tests/test_release_baseline.py

# 可选：静态检查（未安装 shellcheck 时跳过）
sh tools/check-shell.sh

# 本机测试环境自检：缺 jq/openssl/pgrep、非 root、P1E_NET 未开时逐项说明
sh tools/check-test-env.sh

# 共享锁源码与两处注入是否同步（install.sh / mtun-xd）
python tools/sync-lock.py --check
```

Windows（PowerShell）先设临时目录，再跑同一条命令：

```powershell
$env:SUITE_DESKTOP=$env:TEMP
python tests/test_package.py --strict
```

说明：`deploy/lib/mtun-lock.sh` 是共享锁的唯一源码，构建期由
`tools/sync-lock.py` 注入 `install.sh` 与 `package/usr/sbin/mtun-xd`；
`deploy/lib/`、`tools/`、`tests/` 都不进入安装包，也不需要卸载清理。
发版门禁分两类：**A 类本地跨平台必跑**（按手册 §2 A 块逐项执行；本节是常用开发命令摘要。除 `check-test-env.sh` 与 `P1E_NET!=1` 抓包信息项外无 SKIP 例外，`test_package.py --strict` 必须 0 SKIP）；**B 类 Linux / CI 必跑**（`subscription.test.sh`、`core_rollback`、`core_alive`、`b1_fixes`、`p1e_c4_tls`、`test_p1_doh_validate.sh` 与 rootfs 两条 Docker 命令），全部由 `ci.yml` / `release.yml` 的 `test` job 在 `ubuntu-latest` 强制执行，**CI 未全过一律禁止发版**。B 类本地仅在 Linux / WSL（含真实 `python3` 与所需工具）或有 Docker 的环境执行；原生 Windows Git Bash 不作本地必跑（实测 `subscription.test.sh` 与 `test_p1e_c4_tls.sh` 会因 WindowsApps `python3` 占位 stub 启动失败）。本地未执行时写「B 类 Linux 套件未在本地执行，以 CI test 通过为准」（rootfs Docker 未执行时一并如实注明），不得写成已通过，也不得用手工临时 `python3` shim 拼凑结果代替正式 CI。

改生成器时的两个回归脚本：

```sh
node tools/check-yaml-tokens.mjs      # 语法高亮 17 项
node tools/check-copy-integrity.mjs   # 复制完整性 4 项
node tools/check-docs-consistency.mjs # 文档一致性
```

---

## 提交

- 提交信息使用 **Conventional Commits**：`feat:` / `fix:` / `docs:` / `style:` / `chore:` / `refactor:`；
- 一个提交只做一件事，别把「修 bug + 改文案 + 升版本」混在一起；
- **不要在 PR 里改 `APP_VERSION`** —— 版本号由维护者在发版时统一更新（见 `AGENTS.md`）。
- 版本号遵循 SemVer，**MTUN-XD 套件与配置工具共用一个版本号**（配置工具不单独设版本）；GitHub Release 标题、预发布标识和不可变 tag 规则见 [发布与校验](docs-site/reference/release.md) 与 `AGENTS.md`。

---

## 代码约定（摘自 AGENTS.md）

- `package/`、`install.sh`、`control/`、`deploy/`、`generator/` 有行为变化时，发版前才按 SemVer 更新版本号与 CHANGELOG；配置工具不单独设版本；
- 文件保持 **LF**，面向路由器的文本一律 UTF-8；
- Shell 用 POSIX / BusyBox ash，不要用 Bash 专属语法；
- 用户可见输出统一 `▶ / ✔ / ⚠️ / ✘`；
- 写盘前必须 `mihomo -t` 校验，失败不得替换现有配置；
- 不得把密码、token、私钥写进仓库、日志或命令输出。

---

## 发布（维护者）

完整执行步骤、命令与失败处理以 [docs/RELEASE-CHECKLIST.md](docs/RELEASE-CHECKLIST.md) 为**唯一权威手册**；版本格式与产物说明见 [发布与校验](docs-site/reference/release.md)。贡献者不要在 PR 里改 `APP_VERSION` / `PKG_VERSION`，不要提交 `dist/`，也不要手动创建 tag 或 Release。

只有用户明确说「发」才发版。维护者提交 **source release commit**（`APP_VERSION` / `PKG_VERSION` / `CHANGELOG.md` 与源码、文档、测试；**不含 dist**）并 push `main`，随后 release workflow 自动执行：

```text
push main（source release commit）
  → prepare：版本 / LOCKED 与 force 边界 / HEAD 与已有 tag 前置校验（含非 dist 源码树一致性；
            LOCKED 但 DIST 不一致时 force=false/true 均在 prepare 失败）
  → test：生成器单测 + kit 冒烟（独立临时 OUT + trap 清理）+ worker + shell/前端/core 回归 + rootfs DoH
          + YAML/copy/docs + sync-lock + test-env + compat/apply-revision/apply-net
          + 发布状态机/基线对账回归 + 打包自检（--strict，0 SKIP）+ 工作区洁净
  → build-ipk ∥ build-apk → published_check（半发布仅 force=true 可补缺）
  → publish：
      本地生成 kit（KIT_NO_PUBLISH=1，唯一 KIT_OUT）→ build.py kit → build.py dist
        → dist 自洽硬闸门 → check-kit-dist（本地提交前闸门，线上零改动）
        → 采集发布前线上基线（genkit 上传前硬门禁）→ 保存发布前基线 artifact（上传 genkit 前完成）
        → 上传同一批 kit 字节到 genkit（KIT_PUBLISH_FROM_OUT=1，不重打包）→ check-kit-sync（dist ↔ genkit）
        → bot 提交 dist: vX.Y.Z（第二次提交，提交只含 dist/）
        → 建 tag / GitHub Release（先前记录运行前 tag 状态 / commit；正常新发 tag 指向 bot dist commit；已有 Release 只补缺）
        → 制品一致性对账（所有发布：正文 sha / 附件列表 / 核心包 digest / tag 指向，verify-current）
        → CF 线上对账（无条件）→ CF ↔ genkit --remote 终验 → Telegram
  → 发布后：git pull --ff-only 同步 bot dist 提交并验收（verify 历史 + CI 制品对账 + CF / --remote）
```

- **source release commit 与 CI bot 的 `dist: vX.Y.Z` 提交是两次提交**；本地 release commit 不带 dist。
- 不手动 `git tag` / `git push --tags` / 建 Release；已发布 tag/Release 永不改写，已发布版本有问题只能发新 patch。正常新发 tag 由 GitHub 指向本次 bot dist commit（dist: commit 与 source release commit 的非 dist/ 源码树完全一致）；恢复时若 tag 已存在则不移动，记录其完整 commit SHA 并确认已通过 prepare 的非 dist 源码树一致性校验。`tag` 固定正式版本的源码输入（非 dist 源码树），字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见手册 §7），滚动 kit 不随旧 tag 冻结。
- 只有未锁定的半发布状态、且用户明确同意时，才可用 `workflow_dispatch(force=true)` 只补缺、不覆盖；已完整发布（tag + Release + 两个核心包齐全）禁止 `force=true`；全新未进入发布流程（`DIST != v$VERSION` 且 `HAS_TAG=0` 且 `HAS_REL=0`）同样禁止 `force=true`，经用户确认走 `force=false` 正常流程即可；**`LOCKED` 但 `DIST` 不一致**（已发布制品与 main dist 指针不一致）时 `force=true` 与 `force=false` 均在 `prepare` 失败：不得同版本恢复或强推改写 dist/tag/Release，停下排查 main 历史 / 外部改动后递增新 patch（或经用户单独批准的非发布基础设施排查，但不得改写已发布制品）。已有 tag 的 `force` 恢复还必须通过 `HEAD == 远端 main`、tag 祖先/版本/`install.sh` 与非 dist 源码树一致性（`git diff --quiet "$TAG_SHA" HEAD -- . ':!dist'`）校验，失败在 prepare 停止且不建任何 Release/产物；不要求 tag 等于尚未生成的 bot dist commit。
- `release.yml` test job 自含 `ci.yml` test job 的全部必跑项（kit 冒烟使用独立临时父目录 + `mihomo-deploy` OUT + `trap` 清理；worker、shell/core 回归、apply_net、rootfs DoH、发布状态机与基线对账回归等），`test_package.py` 的 CI→release 静态断言会检查（匹配 `tests/test_*.py`，含 `tests/test_release_baseline.py`）；`python3 tests/test_package.py --strict` 下任何 `SKIP` 直接失败，`ubuntu-latest` 必须 0 SKIP。运行中的 Release workflow 禁止手动 Cancel（`concurrency.group: release-main`、`cancel-in-progress: false`），确需中止先获用户明确同意并记录状态；同一 group 最多 1 个运行中 + 1 个排队任务，新 push 可能替换尚未开始的排队任务（不会替换运行中的任务），上一个正式发版未完成前禁止推送下一个 source release commit 或堆积发版提交，排队被替换须核对实际执行的 commit SHA 并写入发布记录；自基线采集 / source release 推送起至发布完成或明确失败前，禁止推无关提交或手动运行 Firmware Release Asset（会 --clobber 写目标 Release 附件）/ 滚动 kit 等改动线上 Release、genkit 或 dist 的任务（冻结规则，CI 另以 pre-upload 门禁对账远端 main SHA == source commit）。
- 本地门禁分 A 类（本地跨平台必跑）与 B 类（Linux / CI 必跑，原生 Windows Git Bash 不作本地必跑），A/B 与发版提交内容核验均在独立子 shell 执行（`set -euo pipefail`），A 块末尾以 `[ -z "$(git status --porcelain)" ]` 要求干净工作区；source release commit 提交后、push 前核验 HEAD 不含 `dist/` 且 `origin/main..HEAD` 未混入 `tools/check-release-baseline.py` / `tools/capture-pre-upload-state.py` / `tests/test_release_baseline.py`；基线脚本改动必须先作为独立普通修复合入 `main`，不得与正式发版 commit 混提。
- 失败处理按窗口 A / B（完整四行恢复判定见手册 §6.1）：窗口 A（进入 `上传同一批 kit 字节到 genkit` 步骤之前：test / build / 本地 kit 生成 / 本地 dist 与 `check-dist-consistency` / `check-kit-dist` 等本地闸门失败，以及 CI `采集发布前线上基线` / `保存发布前基线 artifact` 步骤失败——均在 genkit 上传之前，远端 main SHA 不匹配阻断也在此列）线上零改动，修复后同一版本 `force=false` 正常触发即可；窗口 B 自 genkit 上传操作开始起计算（`publishKit` 先删旧附件再逐个上传，因此 `上传同一批 kit 字节到 genkit` 步骤的上传命令本身报错/超时/部分上传/结果不明，以及随后 `同源闸门（dist ↔ genkit）` / 提交 dist / 建 Release / 制品对账 / CF / `--remote` 任一失败都属 B；仅当本次 CI run 的 `pre-upload-state-<run_id>-<run_attempt>` artifact `complete=true`，且失败后只读复测与 artifact 逐项一致、当前实时远端 main SHA 仍等于基线 `main_dist.commit_sha` 时，才可按窗口 A 入口处理，否则按窗口 B；原始失败窗口仍记 B；本地 `pre-upload-state.json` 仅供 §8 记录，窗口 B 例外只以 CI artifact 判定）立即停止回报，记录 run ID、批次标识与各线上对象状态/摘要；严禁手工上传 genkit、改 dist、建 Release、改 tag 或「Re-run failed jobs」。恢复入口：`DIST != v$VERSION` 且 `HAS_TAG=0` 且 `HAS_REL=0` 的纯 genkit 先行变更经用户确认用 `force=false` 正常流程（`force=true` 会被 `prepare` 判全新未发布拒绝）；未锁定半发布经用户明确同意用 `force=true` 并过 `prepare` / `published_check` 校验；`LOCKED` 且 `DIST == v$VERSION` 仅 CF/`--remote` 未过时只读复查；`LOCKED` 但 `DIST != v$VERSION` 只能递增新 patch。CF 对账或 `--remote` 终验失败但 Release/tag/核心包已齐时，不用 force、不要用「Re-run failed jobs」重跑整个 publish，改用只读 `check-cf-release.py` 与 `sh tools/check-kit-sync.sh --remote` 复查。
- 本地 `make-router-kit` / `build.py kit` 只允许写入临时 OUT 做验证（如 `$(mktemp -d)/mihomo-deploy`）；禁止只跑 `build.py kit` 后提交半更新 `dist/index.html` / `SHA256SUMS`。滚动 genkit + dist 必须单独获得用户授权：同一受控批次（记录批次标识，主仓库可用 workflow run ID 或自定义批次号）内先后完成 genkit 与 dist 全量更新并逐项对账；跨仓库不具备技术上的绝对原子事务，任一侧失败或未完成对账均不得宣布完成，必须保留批次标识、已完成步骤与恢复记录。滚动 kit 只遵守窗口 B 的停止、禁手工补件与批次记录原则，不套用正式发版 §6.1 `LOCKED` / `force` 恢复表；当前仓库无滚动 kit 专用自动发布/恢复入口，半完成时停止回报，禁止临时手工上传 genkit 或手改/提交 `dist/` 拼凑恢复，须走正式 CI 发版链路恢复（当前正式版已 `LOCKED` 时递增新 patch，见手册第 7 节）。
- 发布前用 `tools/check-release-baseline.py snapshot --prev-tag "$PREV_TAG" --out "$BASE/release-baseline.json"` 记录基线（`PREV_TAG` 取发布前 `dist/latest.txt`，基线只写 `/tmp`；JSON 绑定脚本身份 `tool_sha256`，脚本变更后旧基线 `verify` 会失败，需重新 `snapshot`），发布后用 `verify --baseline "$BASE/release-baseline.json" --new-tag vX.Y.Z` 自动核对历史 tag 零变动、上一版 Release 六字段零变动、main `latest.txt == vX.Y.Z` 与基线版本保留包（只负责历史完整性）；当前新 Release 由 CI `publish` 的 `制品一致性对账` 步骤对所有发布执行 `verify-current` 制品一致性对账，本地可只读复核 `python3 tools/check-release-baseline.py verify-current --tag vX.Y.Z --packages-dir .`（成功打印「✔ 当前发布制品校验通过（tag / Release / 核心包 digest）」；`--repo` 非默认时写在子命令前），完整验收须同时看到 CI 制品对账、CF 对账与 `--remote` 终验通过。不再手抄 `gh release view` 或手写 `diff -u`。

---

## 不要提交的内容

- 真实节点订阅、`config.yaml`、面板密码、工具密码、SSH 凭据；
- 构建产物（`dist/` 由发布工作流生成）、临时脚本、抓包文件；
- 与改动无关的格式化（会让 review 变难）。

---

## 报告问题

- **常规 bug / 功能建议**：用 Issue 模板提交；
- **安全漏洞**：不要开公开 Issue，按 `SECURITY.md` 的方式私下报告。

提交 bug 时请附上：

```
固件与版本（如 iStoreOS 25.12 / ImmortalWrt 24.10）
套件版本：mtun-xd version
诊断输出：mtun-xd doctor
相关日志：/tmp/mtun-xd.log 的尾部（先脱敏）
```

`mtun-xd doctor` 的输出通常能直接定位问题，比贴一堆日志有用。

---

## 许可

提交代码即表示同意按仓库现有许可发布：套件本体 MIT，`generator/` 为 GPL-3.0。
