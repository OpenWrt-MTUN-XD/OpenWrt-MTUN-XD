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
- [ ] 只有用户明确同意，才能使用 `workflow_dispatch` 的 `force=true`；且只允许用于同一版本的半发布补齐，绝不用于重写已完整发布的版本。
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

---

## 2. 本地发布前门禁

在仓库根目录执行。**命令块中不要用裸 `cd` 改变后续路径**；需要进入子目录时用子 shell。

```sh
# 1) 生成器单测
(cd generator && bun test tests/unit)

# 2) 打包 + 可复现性 + 安装脚本自检（含两次构建字节一致）
python3 tests/test_package.py

# 3) 兼容模拟与 revision 并发回归
sh tests/test_compat_env.sh
sh tests/test_apply_revision.sh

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
- [ ] `tests/test_package.py` 通过（以「打包自检通过（N 项）」为准，含两次构建字节完全一致）
- [ ] `tests/test_compat_env.sh` 通过（精简 BusyBox / 缺 applet 模拟回归）
- [ ] `tests/test_apply_revision.sh` 通过（revision 乐观锁与写锁回归）
- [ ] `tools/check-shell.sh` 通过；如缺少 ShellCheck，至少完成 `sh -n`，并在记录中注明
- [ ] 四个前端文件 `node --check` 通过
- [ ] YAML 高亮、复制完整性、文档一致性、共享锁同步全部通过
- [ ] `check-test-env.sh` 的环境缺失项已阅读并记录，不影响本次必跑门禁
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
   - 比较 `dist/latest.txt` 与 `gh release view v$VERSION`：
     - 若 `dist/latest.txt == v$VERSION` 且 Release 不存在、且非 `force` → 判定「dist 被本地抢跑」，直接失败，禁止发布。
     - 若 dist 与 Release 都已存在、且非 `force` → `release=false`，跳过发布。
     - 只有 `force=true` 允许对已存在 dist/Release 的同一版本重跑。
4. `test`：生成器单测；静态检查（shell、四个视图 `node --check`、yaml、copy、**docs consistency**、sync-lock、test-env、`git diff --check`）；兼容与 revision 回归（`test_compat_env.sh`、`test_apply_revision.sh`）；打包自检；测试后工作区洁净。
5. `build-ipk` / `build-apk`：并行产出当前版本 APK/IPK 并上传 artifact。
6. `published_check`（已发布检查）：
   - 若 tag 已存在，检查核心 APK/IPK 附件是否齐全；缺任一包判半截状态并失败，不跳过。
   - tag 不存在则继续；核心包齐全时标记 `skip=true`，后续 `publish` 不重复发。
7. `publish`：仅当 `release=true` 且 `published_check.skip != true` 时执行，顺序见第 4 节。

- [ ] 确认 workflow 的 `prepare` 输出 `release=true`（新版本）或按已发布逻辑跳过
- [ ] 确认 `published_check` 未发现半截状态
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
9. **建 GitHub Release / tag**：`python3 build.py release`，标题 `MTUN-XD vX.Y.Z`、tag `vX.Y.Z`（tag 指向 dist 提交）。
10. **强制重跑对账（仅 `force`）**：核对 Release 正文 sha 与附件列表；CF 对账不再放这里。
11. **CF 线上对账（无条件）**：`python3 tools/check-cf-release.py --version "v$VERSION" --timeout 300 --interval 10`，轮询至 `latest.txt`、`SHA256SUMS`、全部 SemVer 核心包摘要、`install.sh` 与 dist 一致；超时失败。
12. Telegram 通知。

- [ ] **第 5–7 任一提交前闸门失败：不得提交 dist、不得建 Release/tag。** 保留失败日志并停止，按第 6 节处理
- [ ] genkit 与 dist 的 kit 必须同批同源；不得只更新一边
- [ ] 只有 `dist: vX.Y.Z` 提交成功后才建 Release；失败时不得手工补 tag/Release
- [ ] `force` 重跑仍有正文/附件/CF 对账；CF 对账在正常发布路径也会执行
- [ ] CF 对账失败：workflow 判失败且不发 Telegram；不手改已存在 Release/tag/dist，按第 6 节处理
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
git ls-remote --tags origin refs/tags/vX.Y.Z
gh release view vX.Y.Z --json name,tagName,assets,url
```

- [ ] Release 标题为 `MTUN-XD vX.Y.Z`、tag 为 `vX.Y.Z`，且非 draft / 非预发布（预发布按规则标 pre-release）
- [ ] tag 指向最终 dist commit；tag 未被移动/重打
- [ ] 核心 APK/IPK 附件齐全且 digest 与 `dist/SHA256SUMS` 一致；`-r1` 固件包如由后续 workflow 生成，不得替换基础包
- [ ] Release 正文由 `release_body()` 生成，含当前 CHANGELOG；无 U+FFFD；小节标题与安装包表无 emoji
- [ ] 本次发布前已有的 tag 与 Release 指向/内容未变（记录对照值）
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

仅在本次改动涉及安装/升级/卸载、包脚本、LuCI 页面、80 端口路由或运行时行为时，在可恢复测试设备上执行：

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
- 保留失败 job 日志与 run 链接，修复代码/环境后重新提交并触发 workflow。
- 若只是测试门禁失败，没有产生任何线上改动，可修复后重跑同一版本（尚未发布）。

### 6.2 dist 已提交、Release 尚未建

- 这是「同一版本半发布」：不得手工建 tag/Release，也不得强推覆盖。
- 必须停下回报；**只有用户明确同意**后，才可用 Actions → Release → Run workflow 传 `force=true` 补齐同一版本。
- `force` 重跑必须完成 Release 正文 sha、附件列表、CF 对账；不得跳过。

### 6.3 已对外发布版本发现问题

- 已发布的 tag、Release、dist 资产不可改写；只能递增 patch 版本并发布新版本。
- 相同版本只有“尚未发完”的半发布状态才允许经用户同意的 `force` 重跑。
- CF 对账失败但 Release 已建：workflow 失败且 Telegram 不发送；不得改 Release/tag/dist，不得手工改 SHA；停在失败状态并回报，经用户同意后再决定重跑或发新 patch。

### 6.4 通用规则

- 不手工跳过失败的 Actions，不伪造对账，不在 dist 与 Release 不一致时宣称发布完成。
- `force` 必须用户明确同意，并核对正文 sha、附件数量、CF 三方；job summary 记录「人工强制重跑」。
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

**执行口径：** 每次正式发版至少完成第 0–6、8 节；第 7 节仅在确需滚动 kit 时适用（且必须先获得单独授权）；第 5.4 节按本次改动范围触发，涉及安装、升级、卸载、包脚本或 80 端口时必做。
