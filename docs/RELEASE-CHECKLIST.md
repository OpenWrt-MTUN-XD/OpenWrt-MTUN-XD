# MTUN-XD 发版手册（唯一权威）

> 本文件是 MTUN-XD（墨枢云境）正式发版的**唯一权威执行手册**。
> `docs-site/reference/release.md`、`AGENTS.md`、`CONTRIBUTING.md`、`docs/ARCHITECTURE.md`
> 只做摘要、版本规范或架构说明；如有冲突，以本文件为准。
>
> 适用：OpenWrt / iStoreOS 上的 MTUN-XD 发版与发布后验收。
> **原则：先在测试路由器验证，再推广到生产路由器。** 不要在承载家庭或办公网络的唯一主路由上做首次安装、卸载或故障注入测试。

---

## 0. 触发与不可变规则

- [ ] **只有用户明确说「发」（发版 / 发）时才更新版本号。** 普通 PR、修复提交或文档改动不得顺手 bump。
- [ ] 改动前已完成影响面评估（调用链 / 同源位置 / 边界场景 / 验证清单）
- [ ] 同一问题链已收口，未把连续补丁拆成多次发版
- [ ] 发版前已核对上一 tag 以来全部用户可感知变更并写入 CHANGELOG
- [ ] 已发布的 **Git tag 与 GitHub Release 永不改写、移动、覆盖或删除**。已发布版本需要修复时，递增版本发布新的 patch。
- [ ] 本地**不生成、不提交 dist/，不建 tag，不建 Release，不传附件**；发布产物全部由 release workflow 在完整闸门通过后生成并提交。
- [ ] 不手改 `dist/`、`dist/latest.txt`、`dist/SHA256SUMS`，不手工执行 `git tag`、`git push --tags`、`gh release create`。
- [ ] 只有用户明确同意，才能使用 `workflow_dispatch` 的 `force=true`；仅允许用于尚未锁定（见第 3 节）的半发布状态，已完整发布（tag + Release + 两个核心包齐全）或全新未进入发布流程的版本禁止 `force=true`。
- [ ] `release.yml` 已配置 `concurrency.group: release-main`、`cancel-in-progress: false`，同一时刻只跑一个发布流程；运行中的 Release workflow 禁止手动 Cancel（GitHub 页面或 `gh run cancel`），确需中止必须先获用户明确同意并记录状态。
- [ ] 发布期间出现失败，按[第 6 节](#6-失败处理)停止并回报；不得强推、伪造对账或让“看起来发完了”替代实际结果。

---

## 1. 版本与源同步

### 1.1 版本选择

- [ ] 按 SemVer 选择 `X.Y.Z`：不兼容/架构调整升 Major，向后兼容功能升 Minor，修复升 Patch；正式版本号不带日期。
- [ ] 已发布版本有缺陷就发新的 patch；不得改旧 tag、旧 Release 或旧 dist 来“修好”已发布版本。
- [ ] 预发布仅用于开发测试：`vX.Y.Z-alpha.N` / `-beta.N` / `-rc.N`；GitHub Release 标 pre-release；APK 内部版本映射见 `docs-site/reference/release.md`。
- [ ] 发布版本**不使用 `+build metadata`**；`APP_VERSION` 含 `+` 会被 `build.py` 拒绝（比较器仍容错忽略 `+...`）。

### 1.2 一次 release commit

以下改动放在**同一个 source release commit**（提交信息用英文，例如 `chore(release): vX.Y.Z`）：

- [ ] `generator/app/state.js`：`APP_VERSION = 'vX.Y.Z'`（带 `v`，无 `+build`）
- [ ] `openwrt/Makefile`：`PKG_VERSION:=X.Y.Z`（不带 `v`，必须一致）
- [ ] `CHANGELOG.md` 顶部：新增 `## X.Y.Z`，只记录相对上一正式版本的实际变更
- [ ] README / docs 中涉及版本或测试计数的数字同步更新
- [ ] 配置工具不单独设版本；套件与配置工具共用 `APP_VERSION`
- [ ] 不包含 `dist/`、tag、Release 或构建产物

> **两次提交：** 本地只提交 source release commit（不含 `dist/`）；CI 发布成功后会由 bot 再提交一次 `dist: vX.Y.Z`（含 `dist/` 与 `install.sh`）。不要把两者混成一次提交，也不要在本地预生成 bot 的 dist 提交。

### 1.3 版本一致性自查

```sh
python3 build.py version                         # 必须输出 X.Y.Z（不带 v）
grep '^PKG_VERSION:=' openwrt/Makefile           # 必须同值
grep "APP_VERSION" generator/app/state.js         # vX.Y.Z
grep "^## X.Y.Z$" CHANGELOG.md                    # 本节存在
```

原生 PowerShell 没有 `grep`，请用下方 PowerShell 块，或在 Git Bash 中执行上方 `sh` 块：

```powershell
# Windows PowerShell 7（不使用 Git Bash）；版本或文件缺失/不一致时必须非零退出
$V = (& py -3 build.py version | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or -not $V) { throw '读不到 build.py 版本号' }
$mkLine = Select-String -Path openwrt/Makefile -Pattern '^PKG_VERSION:=(\S+)$' | Select-Object -First 1
$appLine = Select-String -Path generator/app/state.js -Pattern "APP_VERSION = 'v([^']+)'" | Select-Object -First 1
if (-not $mkLine) { throw '读不到 PKG_VERSION' }
if (-not $appLine) { throw '读不到 APP_VERSION' }
$mk = $mkLine.Matches[0].Groups[1].Value
$app = $appLine.Matches[0].Groups[1].Value
$hasCl = Select-String -Path CHANGELOG.md -Pattern ("^## " + [regex]::Escape($V) + "$") -Quiet
if ($mk -ne $V -or $app -ne $V -or -not $hasCl) {
  throw "版本不一致：build=$V Makefile=$mk APP=$app CHANGELOG=$hasCl"
}
Write-Host "版本一致：v$V"
```

- [ ] `APP_VERSION` 与 `PKG_VERSION` 一致，且 `python3 build.py version` 与 `PKG_VERSION` 一致
- [ ] 已发布 tag 未被修改；未手动创建新 tag
- [ ] 确认没有把订阅、密码、私钥、真实配置或个人网络信息提交到仓库

### 1.4 CHANGELOG 格式

- 使用分组 `### 新增` / `### 优化` / `### 修复` / `### 兼容性`，严格按此顺序排列；没有内容的分组不显示
- 每条只写一个用户能感知的变更，一句话写完；简体中文、中文标点，列表末尾不加句号
- 禁止写内部变量名、测试过程、提交过程或开发自述；确实需要的技术名词用反引号标出并尽量少用
- 只记录相对上一正式版本的实际变化，不写内部开发过程、测试过程及未合并的修改
- 历史已发布段落保持原样；后续新版本按此格式，Release 正文使用 `## 更新内容` / `## 版本与安装包` 无 emoji 模板

### 1.5 旧日期版本迁移口径

- 旧日期版本（`20xx.yy.zz` 格式）的维护中心不会自动提示更新；用户需手动重新执行一次 `install.sh` 升级到**当前最新版本**。
- 安装器在「旧日期格式 → 首个 SemVer 版本」的首次迁移中处理 opkg 的版本顺序差异（使用 `--force-downgrade`），并在安装后立即校验实际版本；从首个 SemVer 版本起按 SemVer 正常升级/比较。
- 文档不得写死某个迁移目标版本号；统一使用“首个 SemVer 版本 / 当前最新版本”表述。

### 1.6 文档同步门禁

- [ ] 对照上一 tag 检查所有用户可感知变更，确认 `README.md`、`README.en.md`、docs-site 对应章节已同步
- [ ] 中英文 README 功能特性列表条目一致；新增配置项、界面功能或建议提示已同时写入中英文 README 与 docs-site
- [ ] 文档缺失视为改动未完成；文档未同步不得发版

### 1.7 发布前 Git 基线与历史基线（写入 /tmp，不进仓库）

所有基线文件只写 `/tmp`（Windows Git Bash 可用 `$TEMP`），**不放进仓库、不弄脏工作区**。

**Git 基线（跑本地门禁前记录，§8 的测试结果绑定此 commit）：**

- [ ] 当前分支必须为 `main`；记录 `git rev-parse HEAD` 与 `git rev-parse origin/main`；source release commit 尚未推送时，说明本地领先 origin/main 的预期提交数（通常为 1，即 source release commit），并记录 `git rev-list --count origin/main..HEAD`。
- [ ] 记录 `git status --short`；除本次预期文件外必须为空。
- [ ] 本地门禁全部跑完后，再次确认 `git rev-parse HEAD` 未变、`git status --short` 无新增脏文件；若源码或测试在测试期间发生变化，必须重跑受影响门禁并重新记录基线。

**历史基线（推送 source release commit 前记录到 /tmp，供 §5.2 逐项对照）：**

- [ ] `git ls-remote --tags origin` 全量 tag→SHA。
- [ ] 上一正式 Release 的 tag / `publishedAt` / 正文 SHA-256 / 资产名与 digest（`gh release view` 后算正文 sha256）。
- [ ] 当前 `dist/SHA256SUMS` 与 `dist/latest.txt` 快照；记录当前版本与 `SHA256SUMS` 中保留的回滚版本号。

```sh
BASE=/tmp/mtun-release-baseline-$(date +%Y%m%d-%H%M%S)
mkdir -p "$BASE"
git branch --show-current | grep -qx main
git rev-parse HEAD | tee "$BASE/head.txt"
git rev-parse origin/main | tee "$BASE/origin-main.txt"
git rev-list --count origin/main..HEAD | tee "$BASE/ahead-count.txt"
git status --short | tee "$BASE/git-status-before.txt"
git ls-remote --tags origin | sort > "$BASE/remote-tags-before.txt"
cp dist/SHA256SUMS dist/latest.txt "$BASE/"
PREV_TAG=<上一版tag>
gh release view "$PREV_TAG" --repo OpenWrt-MTUN-XD/OpenWrt-MTUN-XD \
  --json tagName,publishedAt,body,assets > "$BASE/prev-release.json"
python3 -c 'import hashlib,json,sys; d=json.load(open(sys.argv[1],encoding="utf-8")); print(hashlib.sha256(d["body"].encode("utf-8")).hexdigest())' \
  "$BASE/prev-release.json" > "$BASE/prev-release-body.sha256"
```

---

## 2. 本地发布前门禁

在仓库根目录执行。**命令块中不要用裸 `cd` 改变后续路径**；需要进入子目录时用子 shell。

> **必跑与信息项口径：** 本节与 `release.yml` 的 `test` job 中列出的测试均为**必跑**，失败或整组未执行禁止发版。仅 `sh tools/check-test-env.sh`（环境说明项）与 `P1E_NET!=1` 时的抓包子用例属于手册明确列出的环境/受控网络说明项。`tests/test_package.py` 本地跑**必须完整项数（当前 323 项）且输出无任何 `SKIP:`** 才算通过；出现 `SKIP:`（如缺 node/sh）不得把该次结果算作必跑通过，可换具备工具的环境重跑或仅作参考并注明，最终以 CI test 无 `SKIP` 为准。**本地通过不代替 CI，CI 通过不代替 §5.4 真机验收。**

> `release.yml` 的 `test` job 必须自含 `ci.yml` test job 的全部必跑项（生成器单测、kit 冒烟、worker、shell/core 回归、rootfs 预检与 DoH、发布状态机回归、打包自检等），并保留 release 专属静态检查与工作区洁净检查；`tests/test_package.py` 的 CI→release 静态同步断言必须通过。

```sh
# 1) 生成器单测
(cd generator && bun test tests/unit)

# 2) 打包 + 可复现性 + 安装脚本自检（含两次构建字节一致）
python3 tests/test_package.py

# 3) 兼容模拟与 revision 并发回归
sh tests/test_compat_env.sh
sh tests/test_apply_revision.sh

# 3b) 发布状态机（release.yml 的 prepare / published_check；mock gh/git，需要 bash）
python3 tests/test_release_gates.py

# 4) shell 语法与前端语法
sh tools/check-shell.sh
node --check package/www/luci-static/resources/mtun-xd/common.js
node --check package/www/luci-static/resources/view/mtun-xd/panel.js
node --check package/www/luci-static/resources/view/mtun-xd/generator.js
node --check package/www/luci-static/resources/view/mtun-xd/upgrade.js

# 5) 静态一致性与共享锁
node tools/check-yaml-tokens.mjs
node tools/check-copy-integrity.mjs
node tools/check-docs-consistency.mjs
python3 tools/sync-lock.py --check
sh tools/check-test-env.sh          # 信息项：报告缺 jq/openssl/pgrep 等环境；本身退出 0

# 6) 工作区检查
git diff --check
git status --short
```

- [ ] `bun test` 通过（以实际输出为准）
- [ ] `tests/test_package.py` 通过（完整 **323** 项、**无 `SKIP:`**、含两次构建字节完全一致；以实际输出来源核对）
- [ ] `tests/test_compat_env.sh` 通过（精简 BusyBox / 缺 applet 模拟回归）
- [ ] `tests/test_apply_revision.sh` 通过（revision 乐观锁与写锁回归）
- [ ] `tests/test_release_gates.py` 通过（release.yml 状态机 mock 回归；Windows 需 Git Bash 提供 `bash`）
- [ ] `tools/check-shell.sh` 通过；如缺少 ShellCheck，至少完成 `sh -n`，并在记录中注明
- [ ] 四个前端文件 `node --check` 通过
- [ ] YAML 高亮、复制完整性、文档一致性、共享锁同步全部通过
- [ ] `release.yml` test job 自含 `ci.yml` test job 全部必跑脚本与 rootfs DoH（静态同步断言通过）；本地通过不代替 CI，CI 通过不代替 §5.4 真机验收
- [ ] `check-test-env.sh` 与 `P1E_NET!=1` 的抓包子用例已阅读并记录（信息项），不影响本次必跑门禁；其余测试不得跳过或未执行
- [ ] `git diff --check` 无输出；`git status --short` 为空（除本次 release commit 的预期改动外不应有脏文件）
- [ ] `git diff --name-only -- dist` 为空，且本次 release commit 不含 `dist/`
- [ ] Windows 本地：先设 `$env:SUITE_DESKTOP=$env:TEMP`，使用 `py -3` 替代 `python3`；最终以 Linux CI 结果为准

> 本地只跑校验，不执行发布链路的 `build.py kit` / `build.py dist` / `build.py release` 写仓库 `dist/`。临时 OUT 验证见[第 7 节](#7-滚动-kit-例外)。

---

## 3. 触发与 CI

1. 将 source release commit 推送到 `main`：`git push origin main`。
2. `.github/workflows/release.yml` 自动触发。**禁止手动 `git tag` / `git push --tags` / 手动创建 Release。**
3. `prepare`（查版本）：
   - 运行 `python3 build.py version` 取唯一版本号。
   - 分别查询 `DIST`（`HEAD:dist/latest.txt` 是否等于 `v$VERSION`）、`HAS_TAG`（`git/ref/tags/v$VERSION`）、`HAS_REL`（`gh release view`）与 `CORE_OK`（Release assets 中同时有 `luci-app-mtun-xd-$VERSION.apk` 和 `luci-app-mtun-xd_${VERSION}_all.ipk`）。
   - 定义 **`LOCKED`（已完整发布）** = `HAS_TAG && HAS_REL && CORE_OK`。
   - `gh` 查询使用 `GH_TOKEN`；只有明确的 404 / Not Found 才按不存在处理，鉴权、网络或服务错误直接失败，不得静默通过。
   - `force=true`（必须已获用户明确同意）：
     - `LOCKED` 为真 → 直接失败：「已完整发布，禁止 force=true 重跑或覆盖，请递增 patch 发新版」；
     - `DIST != v$VERSION` 且 `HAS_TAG=0` 且 `HAS_REL=0`（全新未进入发布流程）→ 直接失败：「尚未进入发布流程，不允许 force=true」；
     - 其余未锁定的半发布状态，写 `release=true` 前还必须通过以下 HEAD/tag 前置校验（任一查询或执行失败都 exit 1，绝不进入 build/publish、不建任何 Release/产物）：
       - 当前 `HEAD` 必须等于远端 main 最新 commit（`gh api repos/$GITHUB_REPOSITORY/commits/main --jq .sha` 对比 `git rev-parse HEAD`）；不等或查询失败直接报错。
       - 若 `HAS_TAG=1`：prepare checkout 使用 `fetch-depth: 0`；解析 tag 指向的 commit（`git/ref/tags/$TAG` 的 `.object.type`/`.object.sha`，annotated tag 递归查 `git/tags/<sha>` 直到 commit）→ `git cat-file -e "$TAG_SHA^{commit}"` → `git merge-base --is-ancestor "$TAG_SHA" HEAD` → `git show "$TAG_SHA:generator/app/state.js"` 的 `APP_VERSION` 与 `openwrt/Makefile` 的 `PKG_VERSION` 必须行首精确等于 `v$VERSION` / `$VERSION` → `git diff --quiet "$TAG_SHA" HEAD -- install.sh`。
       - 任一不符：输出 `::error::`（写明 tag 实际指向 SHA 与原因，并说明「已存在 tag 不可移动，禁止恢复并生成 Release，请递增 patch 发新版」）后 exit 1。全部通过才 `release=true`。
   - `force=false`：
     - 仅当 `DIST == v$VERSION` 且 `LOCKED` 为真 → `release=false`，跳过发布；
     - 否则只要 `DIST == v$VERSION` 或 `HAS_TAG=1` 或 `HAS_REL=1`（含 `LOCKED` 但 dist 未同步）→ 半发布或本地抢跑，直接失败：「半发布或本地抢跑，停下回报；补齐须用户同意后 workflow_dispatch force=true」；
     - 其余（全新未发布）→ `release=true`。
4. `test`：自含 `ci.yml` test job 的全部必跑项（生成器单测、kit 冒烟、worker、shell/前端语法、core rollback/alive、b1、P1E、rootfs 预检与 DoH、发布状态机回归、打包自检），另含 release 专属静态检查、sync-lock、test-env、兼容、revision、apply_net 与工作区洁净；`test_package.py` 出现 `SKIP:` 不得算通过，工作区洁净检查必须在最后。
5. `build-ipk` / `build-apk`：并行产出当前版本 APK/IPK 并上传 artifact。
6. `published_check`（已发布检查）：
   - `tag` 不存在 → `skip=false`，继续发布。
   - `tag` 存在且 Release 存在、两个核心包附件齐全 → `skip=true`，后续 `publish` 不重复发。
   - `tag` 存在但 Release 缺失或核心包不全：这是半发布状态。`force != true` → 报错退出（未经用户同意 `force=true` 不得自动补齐）；`force == true` → 输出 `skip=false`，允许 `publish` 补缺。
   - 绝不提示或引导人工创建 Release/tag；`gh` 查询异常必须显式失败。
7. `publish`：仅当 `release=true` 且 `published_check.skip != true` 时执行，顺序见第 4 节。

- [ ] 确认 workflow 的 `prepare` 按 LOCKED / force 规则输出 `release=true`（新版本或用户同意的未锁定半发布）或 `release=false`（仅 dist 同步且已锁定才跳过）；已锁定或全新版本传 `force=true` 被拒绝
- [ ] 若 `force=true` 恢复已有 tag：`prepare` 已完成 HEAD == 远端 main、tag 解引用可读、祖先关系、tag 处版本与 `install.sh` 校验；任一失败在准备阶段 exit 1，未创建任何 Release/产物
- [ ] 确认 `published_check` 对已锁定版本 `skip=true`，对半发布按 force 规则拒绝/允许补缺，且不引导人工创建 tag/Release
- [ ] 确认 `release.yml` test job 自含 `ci.yml` test job 全部必跑脚本与 rootfs DoH（静态同步断言通过）
- [ ] 记录 workflow run 链接；等待全部 job 完成
- [ ] **`force` 必须用户明确同意**；不得自行 dispatch 或跳过失败 job

---

## 4. 发布产物同步（publish 内部顺序）

`publish` 必须按以下顺序执行，任一步失败立即停止：

1. checkout（`fetch-depth: 0`）、setup-bun、下载 ipk/apk artifacts。
2. **出配置工具 kit（并发 genkit）**：`bun scripts/make-router-kit.mjs /tmp/mihomo-deploy`，`KIT_PUBLISH=1`，同时写入 genkit release 与临时 OUT。
3. **kit 拷进 dist**：`python3 build.py kit /tmp/mihomo-deploy`。
4. **更新 dist**：`python3 build.py dist`（写入 APK/IPK、`install.sh`、`latest.txt`、`index.html`、`SHA256SUMS`）。
5. **dist 自洽硬闸门**：`python3 tools/check-dist-consistency.py --version "v$VERSION"`：
   - `dist/latest.txt == vX.Y.Z`
   - `dist/index.html` 引用的本地文件与包文件都存在，当前版本 APK/IPK 存在且被引用
   - `SHA256SUMS` 全量校验（无缺、无多、无重复）
   - `dist/install.sh` 与根 `install.sh` 字节一致
   - `dist/generator.sh` 与 `generator/deploy/generator.sh` 一致
6. **源码 kit 同步闸门**：`python3 tools/check-kit-dist.py /tmp/mihomo-deploy dist "v$VERSION"`（fresh kit 与 dist 文件逐字节一致、CGI 执行位、`APP_VERSION` 正确）。
7. **同源闸门**：`sh tools/check-kit-sync.sh`（dist 与 genkit 三个文件摘要一致）。
8. **提交 dist 和 install.sh**：bot 提交 `dist: v$VERSION` 并 push。这是 CI 的第二个提交（source release commit 已在 main）。
9. **建 GitHub Release / tag**：`python3 build.py release`，标题 `MTUN-XD vX.Y.Z`；tag 不存在时新建并指向刚提交的 dist commit；tag 已存在时不移动，按 6.2 核对并记录实际指向。Release 不存在时创建并上传全部核心包；已存在时只补缺失附件，不 PATCH 正文/名称、不 DELETE、不重传同名附件。
10. **强制重跑对账（仅 `force`）**：正文只核对 SHA-256、不改写；核对附件列表；两个核心包的 GitHub asset digest 与本次本地构建包实算 SHA-256 必须一致（digest 为空则下载附件实算），已有同名附件摘要不一致立即失败；job summary 记录「人工强制重跑」、实际补齐上传与校验结果。CF 对账不再放这里。
11. **CF 线上对账（无条件）**：`python3 tools/check-cf-release.py --version "v$VERSION" --timeout 300 --interval 10`，轮询至 `latest.txt`、`SHA256SUMS`、全部 SemVer 核心包摘要、`install.sh` 与 dist 一致；超时失败。
12. Telegram 通知。

- [ ] **第 5–7 任一提交前闸门失败：不得提交 dist、不得建 Release/tag。** 保留失败日志并停止，按第 6 节处理
- [ ] genkit 与 dist 的 kit 必须同批同源；不得只更新一边
- [ ] 只有 `dist: vX.Y.Z` 提交成功后才建 Release；失败时不得手工补 tag/Release
- [ ] 已有 Release 补齐只补缺失附件：不 PATCH 正文/名称、不 DELETE、不重传同名附件
- [ ] `force` 重跑仍有正文 SHA、附件列表、核心包 digest 校验与 CF 对账；已有同名附件摘要必须与本次构建一致，绝不覆盖
- [ ] CF 对账失败：workflow 判失败且不发 Telegram；不手改 Release/tag/dist/SHA，不用 force，也不用 Re-run failed jobs 重跑整个 publish（见 6.3）
- [ ] 记录 `prepare`/`test`/`build-ipk`/`build-apk`/`published_check`/`publish` 全部 job 状态与失败日志位置

---

## 5. 发布后验收

### 5.1 同步 bot 提交并做本地制品核对

```sh
git fetch origin main
git pull --ff-only
git log -2 --oneline                              # 应见 dist: vX.Y.Z 与 source release commit
python3 tools/check-dist-consistency.py --version vX.Y.Z
git status --short
```

- [ ] `git pull --ff-only` 成功；记录最终 **dist commit** 哈希（`dist: vX.Y.Z`）
- [ ] `dist/latest.txt` == `vX.Y.Z`
- [ ] `dist/index.html` 所有本地链接存在；当前版本 APK/IPK 与上一版回滚包齐全
- [ ] `SHA256SUMS` 全量校验通过（与 dist 实际文件一致）
- [ ] `dist/install.sh` 与根 `install.sh` 字节一致
- [ ] `dist/generator.sh` 与 `generator/deploy/generator.sh` 一致
- [ ] `dist/mihomo-deploy.tar.gz` / `.zip` 内 `config/state.js` 的 `APP_VERSION` 为 `vX.Y.Z`
- [ ] 工作区干净；未把 bot 的 dist 提交与 source release commit 混为一次

### 5.2 GitHub Release / tag / 历史未变

```sh
BASE=/tmp/mtun-release-baseline-<timestamp>          # §1.7 记录的基线目录
git ls-remote --tags origin refs/tags/vX.Y.Z
gh release view vX.Y.Z --json name,tagName,assets,url
git ls-remote --tags origin | sort > "$BASE/remote-tags-after.txt"
diff -u "$BASE/remote-tags-before.txt" "$BASE/remote-tags-after.txt"   # 原有 tag 指向不得变化，仅允许新增本次 tag
```

- [ ] Release 标题为 `MTUN-XD vX.Y.Z`、tag 为 `vX.Y.Z`，且非 draft / 非预发布（预发布按规则标 pre-release）
- [ ] tag 指向最终 dist commit；tag 未被移动/重打
- [ ] 核心 APK/IPK 附件齐全且 digest 与 `dist/SHA256SUMS` 一致；`-r1` 固件包如由后续 workflow 生成，不得替换基础包
- [ ] Release 正文由 `release_body()` 生成，含当前 CHANGELOG；无 U+FFFD；小节标题与安装包表无 emoji
- [ ] 对照 `/tmp` 历史基线逐项比对：远端原有 tag 指向一个都不变（仅允许本次新增 tag）；上一正式 Release 的 tag / `publishedAt` / 正文 SHA-256 / 资产名与 digest 全不变；`dist/SHA256SUMS` 与 `latest.txt` 的旧版本保留项未丢
- [ ] 若为 `force` 补齐且恢复前 tag 已存在：记录 tag 实际指向 commit，确认指向预期提交；非预期立即停止并改走新 patch
- [ ] 记录 Release URL 与 tag 目标提交
- [ ] 不删除已发布 tag、Release 或附件；历史版本保持可下载
- [ ] 如需清理 Actions 运行记录：只清理当前与上一正式版本之前的已完成运行，保留进行中的运行与近两版发布记录
- [ ] 清理记录不得替代 tag/Release/dist/CF 对账

### 5.3 CF 线上与同源核对

```sh
python3 tools/check-cf-release.py --version vX.Y.Z --timeout 300 --interval 10
sh tools/check-kit-sync.sh
for f in latest.txt SHA256SUMS install.sh generator.sh mihomo-deploy.tar.gz mihomo-deploy.zip; do
  curl -fsSL --max-time 60 "https://mtun-xd.wxcircle.top/$f" -o "/tmp/cf-$f" &&
    cmp -s "/tmp/cf-$f" "dist/$f" && echo "OK $f" || { echo "MISMATCH $f"; exit 1; }
done
rm -f /tmp/cf-*
```

- [ ] 轮询至 CF `latest.txt == vX.Y.Z`、`SHA256SUMS` 与 dist 字节一致
- [ ] CF 上全部 SemVer 核心包（当前 `1.x` 与保留的上一版）实际 SHA-256 与 dist 清单一致
- [ ] CF `install.sh` 与 dist 字节一致；线上 `install.sh` 含本次涉及的安装器修复
- [ ] CF `generator.sh`、kit tar/zip 与 dist 一致；`check-kit-sync.sh`（dist ↔ genkit）通过
- [ ] 记录 CF 对账结果与首次一致时间；超时未一致按第 6 节处理

### 5.4 真机验收（按变更范围触发）

仅在本次改动涉及**安装、升级、卸载、包脚本、LuCI 页面、配置工具/配置生成、80 端口路由或运行时行为**时，在可恢复测试设备上按对应范围执行；未验证项如实注明，不把未执行写成通过：

- [ ] 记录设备型号/架构、系统版本、APK 或 OPKG、升级前 `mtun-xd status` / `version` / 核心与面板版本
- [ ] 记录升级前 `config.yaml` SHA-256 与工具密码文件是否存在（不打印密码）
- [ ] 备份配置与关键数据到路由器外部；备份含敏感信息，不得贴入公开日志
- [ ] 从官方入口安装/升级当前版本（CF 镜像优先）；涉及旧日期版本迁移时，验证手动执行一次 `install.sh` 可完成迁移，无 `Not downgrading` 静默失败
- [ ] 包安装成功、实际版本等于目标版本；`mtun-xd status` 的 `MTUN-XD：vX.Y.Z` 行显示统一版本
- [ ] `config.yaml` 哈希未变、核心运行中、`mtun-xd doctor` 无错误
- [ ] LuCI 控制面板、配置工具、维护中心正常；80 端口 `expose status` 符合预期
- [ ] 日志无明文凭据；临时文件与安装包已清理
- [ ] 仅在测试设备验证卸载；普通卸载保留配置，重装可恢复
- [ ] 升级路径与差异项结果记入第 8 节；未验证项如实注明

---

## 6. 失败处理

### 6.1 CI 在提交 dist 之前失败

- 不手工补 tag、Release、附件或 dist；不直接改 `dist/latest.txt` / `SHA256SUMS`。
- 保留失败 job 日志与 run 链接，修复代码/环境后重新提交并触发 workflow；这没有产生任何线上改动，同一版本正常触发（`force=false`）即可，不需要 `force`。

### 6.2 半发布状态（dist 已提交但 Release/tag 未完成，或 tag/Release 已建但核心包不全）

- 停下回报；不得手工建 tag/Release、不得传附件、不得强推覆盖。
- **只有用户明确同意**后，才能用 Actions → Release → Run workflow 传 `force=true` 补齐同一版本；CI 只补缺失项，不覆盖：不移动已存在 tag、不改 Release 正文、不删改已有同名附件。
- `force` 重跑必须完成正文 SHA、附件列表、核心包 digest 与 CF 对账；不得跳过。
- 边界：若恢复前 tag 已存在，tag 不会移动；验收时必须记录 tag 实际指向的 commit。若指向非预期提交，停止回报，改走新 patch。
- 已有 tag 的恢复在 `prepare` 阶段即强制校验 HEAD == 远端 main、tag 解引用可读、tag commit 是 HEAD 祖先、tag 处 `APP_VERSION`/`PKG_VERSION` 正确且 `install.sh` 与 HEAD 一致；不合格在创建任何 Release/产物前直接失败并报出实际 tag SHA，不再只依赖事后人工发现。

### 6.3 已完整发布版本及 CF 对账失败

- 已完整发布（`LOCKED` = tag + Release + 两个核心包齐全）的 tag、Release、dist 与附件永不改写；发现问题只能递增 patch 发新版，`prepare` 对已完整发布版本直接拒绝 `force=true`。
- CF 对账失败但 Release / tag / 核心包已齐：workflow 失败、不发 Telegram；不得手改 Release/tag/dist/SHA，也不用 `force` 重发，**禁止在 GitHub 页面用「Re-run failed jobs」重跑整个 `publish`**（会重走提交 dist 与发布步骤）；改用只读命令 `python3 tools/check-cf-release.py --version vX.Y.Z --timeout 300 --interval 10` 复查并排查 CF 缓存/回源。制品本身有错则发新 patch。

### 6.4 通用规则

- 不手工跳过失败的 Actions，不伪造对账，不在 dist 与 Release 不一致时宣称发布完成。
- `force=true` 必须用户明确同意，且只允许未锁定的半发布状态；已完整发布或全新未进入发布流程时由 `prepare` 直接拒绝。
- `force` 对账保留正文 SHA（只核对、不改写）、附件列表、核心包 digest 与 CF；只补缺、不覆盖已有附件；job summary 记录「人工强制重跑」。
- `release.yml` 已有 `concurrency.group: release-main` 且 `cancel-in-progress: false`，同一时刻只跑一个发布流程；运行中的 Release workflow 禁止手动 Cancel（GitHub 页面或 `gh run cancel`），确需中止必须先获用户明确同意并记录当前状态。
- 任何失败都记录：失败 job/step、run 链接、日志片段（脱敏）、当前线上状态。

---

## 7. 滚动 kit 例外

**滚动配置工具包（kit）不属于正式发版。**

- 滚动 kit 发布在独立仓库 `OpenWrt-MTUN-XD/genkit`（tag `genkit`）；主仓库 GitHub Release 只放正式版本。
- 滚动 kit 不更新 `APP_VERSION` / `PKG_VERSION`，也不产生新的主仓库 tag/Release。
- **本地 `make-router-kit` / `build.py kit` 只允许写入临时 OUT 目录做验证**（例如 `/tmp/mihomo-deploy`）；**禁止**把 `build.py kit` 指向仓库 `dist/` 后提交半更新的 `dist/index.html`、`dist/SHA256SUMS` 或 kit 文件。
- **禁止手工把 kit 文件复制进 `dist/`**，也禁止单独提交 `dist/index.html` 或 `SHA256SUMS` 的部分更新。
- 若确需滚动更新 genkit + dist：必须**单独获得用户明确授权**，由受控流程在同一批原子操作中同时更新 genkit 与 dist 全量文件，并完成 `check-kit-dist`、`check-kit-sync`、`dist` 自洽与 CF 对账；不得只更新其中一边或留下半更新状态。无法满足原子更新时，改走正式 patch 发版。
- 正式发版由 CI 按第 4 节一次生成 kit + genkit + dist；`tag` 只承诺复现 `install.sh` 与两种包，不冻结 kit。
- kit 内文本只允许 LF；内容指纹与版本戳必须稳定；本地与 CI 的 zlib 字节可能不同，跨环境比对以 CI 产物为准。

---

## 8. 发布记录模板

每次发布复制填写并附在发布记录/回复中：

| 项目 | 记录 |
| --- | --- |
| 版本号（SemVer） | `vX.Y.Z` |
| 发布前基线与测试绑定 commit | source release commit；测试后复验 HEAD；`/tmp` 基线路径（origin/main、上一版 Release、dist 快照） |
| 源 release commit | `chore(release): vX.Y.Z` 的 commit SHA |
| 最终 dist commit | `dist: vX.Y.Z` 的 commit SHA |
| tag / Release | `vX.Y.Z` / `MTUN-XD vX.Y.Z` URL |
| Workflow run | run 链接 + 结论（success/failure） |
| 自动化门禁 | bun / package / compat / apply / shell / docs / sync-lock 结果 |
| dist 自洽闸门 | `check-dist-consistency` 结果；index / SHA256SUMS 核对结果 |
| kit / genkit 闸门 | `check-kit-dist`、`check-kit-sync` 结果 |
| 核心包与 digest | APK / IPK 文件名、大小、SHA-256（与 Release digest 一致） |
| CF 对账 | latest / SHA256SUMS / 核心包 / install.sh / kit；首次一致时间 |
| 历史未变 | 对照的旧 tag / 旧 Release / digest 未变 |
| 真机验收（如适用） | 设备、升级前后版本、`doctor`、`config.yaml` 哈希、页面/端口结果 |
| 结论 | 通过 / 回滚 / 修复后发新 patch |
| 备注 | 失败与异常说明（脱敏） |

---

**执行口径：** 每次正式发版至少完成第 0–6、8 节；第 7 节仅在确需滚动 kit 时适用（且必须先获得单独授权）；第 5.4 节按本次改动范围触发，涉及**安装、升级、卸载、包脚本、LuCI 页面、配置工具/配置生成、80 端口路由或运行时行为**时必做；未验证项如实注明，不把未执行写成通过。
