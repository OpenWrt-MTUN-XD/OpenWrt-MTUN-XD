# MTUN-XD Agent Guide

本文件是仓库级持久约定。仓库中的更具体 `AGENTS.md`（如有）优先于本文件。

## 项目目标

MTUN-XD 是一个 OpenWrt / iStoreOS 管理套件，把以下内容整合进 LuCI「服务 → MTUN-XD」：

- Mihomo 核心
- MetaCubeXD 官方面板
- 浏览器端配置生成器
- 核心 / 面板 / 控制台安装、升级、卸载与 80 端口接入

核心和面板不随包发布；安装时优先经 CF 反代从 GitHub Release 获取，并校验官方 SHA-256。

## 产品理念与工程落地

六项产品取舍不是宣传语，是设计约束；动代码时按这张表落地：

| 产品理念 | 工程落地 |
|---|---|
| 配置可审计 | 固定输出键序；改生成逻辑必须过 Diff / Golden |
| 边界清晰 | 每个副作用（写文件、重启内核、删文件）必须显式、可回滚、有说明 |
| 默认克制 | 新功能默认关闭或零影响；默认配置变化要单独说明 |
| 部署可靠 | GEO 数据本地预置；安装路径必须有真机验证 |
| 质量可验证 | `tests/test_package.py` 自检 + `generator/tests/golden` 基线随改动同步 |
| 节点自主 | 不提供订阅托管与自动拉取；用户自带节点仍可导入 |

## 开始工作前

- 先看 `git status --short --branch`，保留用户已有的未提交改动。
- 版本号唯一来源：`generator/app/state.js` 的 `APP_VERSION`（SemVer，带 `v`；MTUN-XD 套件与配置工具共用，配置工具不单独设版本）。
- 先读 `README.md`、`CHANGELOG.md` 和相关文件头部注释；本项目大量约定写在源码注释里。
- 默认使用中文回复。用户要求“直接做”时，正常范围内的诊断、修改、测试、发布和真机验证应直接执行。
- 不要把不同路由器混为一谈。涉及真机时必须明确目标 IP / 域名、固件版本和当前连接方式。

### 改动前影响面评估

涉及用户可感知行为、默认值、网络环境、文案或发布链路的改动，动手前必须先完成简短评估：

- **触发条件与完整调用链**：从哪里触发、经过哪些层、最终写入/显示什么。
- **同源位置**：默认值、初始化、UI、引擎、文案、文档、测试、Golden、打包/发布脚本是否有同一口径。
- **边界场景**：空节点、生成失败、WAN 探测失败、不同 TUN 栈/节点类型/接入方式、旧版本升级等。
- **最小改法与不能改变的行为**：明确最小改动范围，守住与本次无关的既有行为与兼容性。
- **验证清单及文档/发布说明影响**：列出必须跑的回归断言与需要同步的 `README.md`、`README.en.md`、docs-site 章节和 CHANGELOG 记录；文档缺失视为改动未完成。

同一问题链先全部收口，再出单条执行指令；不得只修表象就结束。用户要求直接做时也要先过一遍影响面，涉及默认值、网络环境、发布链路的必须显式列出。

## 目录与事实来源

- `package/`：打进套件的文件。
- `control/`：apk/opkg 生命周期脚本。
- `install.sh`：官方安装 / 修复 / 升级入口。
- `build.py`：ipk/apk、dist、Release 构建。
- `deploy/`：随包的 nginx / HAProxy 80 端口适配脚本。
- `generator/`：配置生成器源码和测试，GPL-3.0。
- `dist/`：自动发布产物，**只能由 release workflow 在完整闸门通过后提交**；本地不得手改或写入半更新产物。
- `tests/test_package.py`：打包、安装脚本、输出约定和发布一致性自检。

仓库按目录分许可：套件本体 MIT，`generator/` GPL-3.0。

## 常用验证命令

> 正式发版的完整必跑清单与顺序见 `docs/RELEASE-CHECKLIST.md` 第 2 节；下列只是常用开发命令。

```powershell
# 生成器单测（需要 Bun；CI 每版都会跑）
cd generator
bun test tests/unit

# 打包 + 可复现性 + 安装脚本自检（发版门禁用 --strict：任何 SKIP 直接失败，完整全部项且 0 SKIP 才算通过）
cd ..
$env:SUITE_DESKTOP=$env:TEMP
python tests/test_package.py --strict

# 只检查现有包
python tests/test_package.py --no-build

# 发布基线快照 / 历史对账离线回归（不访问真实 GitHub）
python tests/test_release_baseline.py

# 版本
python build.py version
```

Windows 没有 `sh` 在 PATH 时，可使用：

```powershell
& 'C:\Program Files\Git\usr\bin\sh.exe' -n install.sh
& 'C:\Program Files\Git\usr\bin\sh.exe' -n package/usr/sbin/mtun-xd
& 'C:\Program Files\Git\usr\bin\sh.exe' -n deploy/mihomo-haproxy.sh
```

同时检查：

```powershell
node --check generator/app/state.js
node tools/check-yaml-tokens.mjs     # 高亮器 17 项
node tools/check-copy-integrity.mjs  # 复制完整性 4 项
sh tools/check-kit-sync.sh           # kit 与 dist/ 同源
sh tools/check-shell.sh              # 全部 shell 脚本语法
git diff --check
```

发版门禁分两类：**A 类本地跨平台必跑**（§2 A 块；除 `check-test-env.sh` 与 `P1E_NET!=1` 抓包信息项外无 SKIP 例外，`test_package.py --strict` 必须 0 SKIP）；**B 类 Linux / CI 必跑**（`subscription.test.sh`、`core_rollback`、`core_alive`、`b1_fixes`、`p1e_c4_tls`、`test_p1_doh_validate.sh` 与 rootfs 两条 Docker 命令），全部由 `ci.yml` / `release.yml` 的 `test` job 在 `ubuntu-latest` 强制执行，**CI 未全过一律禁止发版**。B 类本地仅在 Linux / WSL（含真实 `python3` 与所需工具）或有 Docker 的环境执行，**原生 Windows Git Bash 不作本地必跑**（实测 `subscription.test.sh` 与 `test_p1e_c4_tls.sh` 会因 WindowsApps `python3` 占位 stub 启动失败）；本地未执行时记录「B 类 Linux 套件未在本地执行，以 CI test 通过为准」，不得写成已通过，也不得用手工临时 `python3` shim 拼凑结果代替正式 CI。本地 A 类通过不代替 CI，CI 通过不代替真机验收。A/B 门禁与发版提交内容核验在独立子 shell 中执行（`set -euo pipefail`），A 块末尾以 `[ -z "$(git status --porcelain)" ]` 要求干净工作区（在 source release commit 提交后执行）；source release commit 提交后、push 前核验 HEAD 不含 `dist/` 且 `origin/main..HEAD` 未混入 `tools/check-release-baseline.py` / `tools/capture-pre-upload-state.py` / `tests/test_release_baseline.py`，基线脚本改动先作为独立普通修复合入 `main`。

## 修改纪律

- **提交信息用英文**（Conventional Commits：`type(scope): summary`），祈使句、不超过 72 字符；需要时正文也用英文。面向用户的 `CHANGELOG.md`、README、界面文案保持中文；PR / Issue 标题用英文。
- **发布说明（CHANGELOG）**：使用分组 `### 新增` / `### 优化` / `### 修复` / `### 兼容性`，按此顺序排列；无内容的分组不写；每条只写一个用户能感知的变更、一句话写完，简体中文、中文标点、列表末尾不加句号；禁止写内部变量名、测试过程、提交过程或开发自述，技术名词用反引号标出并尽量少用；只记录相对上一正式版的实际变化；历史已发布段落不改写。
- `package/`、`install.sh`、`control/`、`deploy/` 或 `generator/` 有**功能或行为**变化时，发布前必须更新 `APP_VERSION` 和 `CHANGELOG.md`。
- **文档同步硬门禁**：新增功能、默认值或用户可感知行为变化，必须在同一个 commit 同步更新 `README.md`、`README.en.md`、docs-site 对应章节与测试；禁止留到发版时补文档。
- 新增配置项、界面功能或建议提示时，必须同时写入中英文 README 功能特性列表与 docs-site 对应页面；文档缺失视为改动未完成，不得提交或进入发版。
- **纯排版 / 文案 / 注释 / 样式改动不 bump 版本号**，随下一个功能版本一起发；避免为一个空格或一行对齐单独发版。
- **改脚本 / 样式 / 文档可以直接推**：推送本身不触发发版 —— release 工作流只有在 `APP_VERSION` 变化时才会真正发布（版本没变时 `prepare` 判 `release=false` 直接跳过）。
- **只有用户明确说「发版 / 发」时才更新 `APP_VERSION`**。「顺手改版本号」才是发版的唯一触发点。
- **版本号采用 SemVer**：`vMAJOR.MINOR.PATCH`（Git tag / Release / 界面），`APP_VERSION` 带 `v`，`PKG_VERSION`、包版本与程序内部版本不带 `v`。开发测试可用 `-alpha.N` / `-beta.N` / `-rc.N` 预发布标识，优先级低于同核心正式版。发布版本不使用 `+build metadata`：`APP_VERSION` 含 `+` 会被 `build.py` 拒绝（比较器仍容错忽略 `+...`）。
- **套件与配置工具共用一个版本号**：配置工具不再单独设版本，`mtun-xd status` 只显示一行 `MTUN-XD：vX.Y.Z`。正式版本号不得包含日期，构建日期与提交 SHA 分开记录；当前只保留 SemVer tag，已发布 tag 永不改写。
- **GitHub Release 标题统一为 `MTUN-XD vX.Y.Z`**。已发布的 Git tag 永不覆盖、不修改；有问题就发布新版本。
- **已发布资产永久保留**：已发布的 Git tag、GitHub Release 及其附件不删除、不覆盖、不改名；`CHANGELOG.md` 历史段落保持原样。
- **Actions 运行记录策略**：GitHub Actions 运行记录不属于发布资产，可定期清理；只保留当前与上一正式版本相关的运行以及进行中的运行，更早的已完成运行可删除。清理运行不影响 tag、Release、附件、dist 与线上包，也不能替代发布验收对账。
- **不恢复 1.0.0 前运行时兼容；历史 CHANGELOG 记录保留**：旧日期→SemVer 首次迁移只保留 `install.sh` 的安装迁移路径（v1.0.1 行为）；版本比较、版本保留、旧界面/旧 console 桥接、旧面板修补均按当前 SemVer 实现，不再新增旧日期或 8.x 分支。`tests/test_package.py` 有对应残留护栏；`CHANGELOG.md` 的 1.0.0 前旧日期历史段落保留不删。
- **source release commit 与 CI bot 的 `dist: vX.Y.Z` 提交是两次提交**：本地 release commit 只含版本、CHANGELOG、源码、文档与测试，**不带 `dist/`**；CI 全部闸门通过后另行提交 `dist: vX.Y.Z`（只允许修改 `dist/`，其中含 `dist/install.sh`；若提交范围出现非 `dist/` 文件则拒绝 push）。不要把两者合成一次提交，也不要本地预生成 bot 的 dist 提交。
- **CGI 抽检**：`mihomo-apply` 不在 ipk/apk 内（由生成器 kit 安装），包检只能查 `usr/sbin/mtun-xd`；装完必须在真机 `/www/cgi-bin/mihomo-apply` 抽查一次 —— 无 `docker` / `CONTAINER` / `pidof` / `'/mihomo/'`，且判活委托 `mtun-xd core-state`。
- 提交前确认没有把版本号顺手改掉（`git diff generator/app/state.js` 应为空，除非本次就是发版）。
- **`dist/` 只能由 release workflow 在完整闸门通过后提交**：本地不得手改 `dist/`、`latest.txt`、`SHA256SUMS`；`build.py dist` 固定写入仓库 `dist/`，**本地禁止运行**；不得用 `build.py kit` / `build.py release` 写入仓库 `dist/`，也不得单独提交半更新的 `dist/index.html` 或 `dist/SHA256SUMS`。本地 `make-router-kit` / `build.py kit` 只允许写到临时 OUT 做验证（见 `docs/RELEASE-CHECKLIST.md` 第 7 节）。
- **禁止手工往 `dist/` 复制文件**。正式发布的全部 `dist/` 改动由 CI 与 `dist: vX.Y.Z` 一次提交；dist 已是本版但 Release 不存在的本地抢跑会被 `prepare` 硬闸门拒绝。
- 推送本身也会触发 CF 重新部署一次（即使 `dist/` 没变）；推文档时默认会走一趟部署，别顺手带别的改动。
- 保持 LF。Windows 下的 CRLF 会直接破坏路由器 shell 脚本执行。
- shell 优先 POSIX / BusyBox ash，避免 Bash 专属语法。
- 面向路由器的文本文件继续使用 UTF-8。
- 用户可见输出使用统一的 `▶ / ✔ / ⚠️ / ✘` 步骤格式。
- 包管理器流水账、postinst 杂项和临时下载进度应收进日志，成功时只显示结果。
- 不改 MetaCubeXD 构建产物；只允许生成外壳配置、主题注入和空 Service Worker 等套件自有文件。
- 默认面板密码 `123456` 是用户明确保留的产品设置，不要擅自替换。
- 重跑安装时，配置和核心都没变化就不要重启内核。
- **内核判活只有一个答案：`core_alive`。** 不要用 `pidof mihomo`、9090 应答或 `/version` 反推「内核在跑」；端口只能回答「API 能不能连通」。

## 发版批次门禁

- 修复 / 优化提交默认只改源码、测试与文档，不改 `APP_VERSION` / `PKG_VERSION`
- 同一功能的缺陷、语义、默认值、文案、测试、文档必须一次性收口；同一问题链全部收口后，再由用户明确说「发」，才做版本提交并发布**一个** patch
- 发版前必须核对上一 tag 以来全部用户可感知 commit 是否进入 `CHANGELOG.md`
- 线上紧急缺陷经用户明确要求可提前发版；其余不得按单条修复连续发版

## 防复发

- 缺陷修复至少补一项可执行回归断言（单测 / 静态检查 / Golden / 可复现脚本），不能只改实现
- 属于流程、口径或文案规则的问题，同步补进文档或检查脚本，把规则变成可检查的约束

## UI 视觉与交互规范

适用于 LuCI 三页（控制面板 / 配置工具 / 维护中心）以及生成器页面的所有视觉调整。
核心原则：**克制用色、统一对齐、最小改动、实际验证**；**不以个人审美替代既定规范**。

### 颜色

- **最小着色**：只给需要强调的**状态值、操作结果、异常信息**着色，不扩大到整行或整段。
- **语义一致**：同一状态在徽标、日志、提示里用同一个变量（定义在
  `package/www/luci-static/resources/mtun-xd/common.js` 的 `themeApply()`）：

  | 语义 | 变量 |
  | --- | --- |
  | 运行中 | `--mh-ok` / `--mh-ok-bg` |
  | 已停止 | `--mh-idle` / `--mh-idle-bg` |
  | 启动中 / 停止中 | `--mh-busy` / `--mh-busy-bg` |
  | 更新中 | `--mh-warn` / `--mh-warn-bg` |
  | 异常 / 失败 / 超时 | `--mh-err` / `--mh-err-bg` |

- **默认中性**：时间戳、字段名（如 `状态：`）、普通说明文字保持正文默认色。
- **主题适配**：颜色一律走 CSS 变量，明暗两套都要能给对；禁止写死十六进制。

### 日志输出

- `[HH:MM:SS]` 时间戳始终默认正文色。
- 字段名（`状态：` 等）始终默认正文色。
- 状态值单独着色：运行中绿 / 已停止灰 / 启动中·停止中蓝 / 更新中橙 / 异常·失败·超时红。
- `✔ / ✘ / →` 这类**独立结果行**（没有时间戳前缀）允许整行着色。
- 没有匹配规则的普通日志保持默认正文色。

### 信息层级（重要）

**不要为了突出状态而牺牲信息层级。** 强调状态值，不等于把整行都染色：

```text
推荐：  [12:39:05] 状态：运行中
         └─ 默认色 ─┘ └ 绿 ┘
错误：  [12:39:05] 状态：运行中      ← 整行染色，时间戳和字段名被一起错误强调
```

### 布局与对齐

- 同类元素保持统一尺寸、间距与对齐方式。
- 状态徽标在所属内容区域**水平居中**，不随左侧文字长度漂移。
- 操作按钮保持统一高度；不要无意义地加大宽度或字号。
- 标题、正文、日志的缩进要视觉协调（同一左缘或明确的层级缩进）。
- 优先保持原有布局；局部调整不得影响其他区域。

### 修改纪律（UI 相关）

- 最小范围修改，不顺手重构无关代码。
- 不擅自改变已有布局、字号、颜色、间距和交互行为。
- 改前先看同类组件，改后必须**看实际渲染**（真机或本地截图 / computed style），
  不能只确认「代码改完了」。
- 发现规范冲突或视觉异常，先说明再调整；不拿个人喜好覆盖本规范。

## 文档与源码一致性

- 写进文档的「命令会做什么」必须沿**完整调用链**核对，不能只看函数名或单个函数：
  例：`install_core()` 本身会装核心，但上层 `setup` 先判「已存在就跳过」，所以不能写成「每次都会升级核心」。
- 文档摘要 / 审查摘要只能当作**待验证的声明**，不能反过来当作源码依据。
- 行为、文案、默认值、生成结果发生变更时，必须在同一批推送内更新对应文档页；文档未同步视为未完成。
  提交可按 fix / test / docs 前缀拆分，约束的是文档是否同步，不是是否合并为单个提交。
- 改完文档后，至少核对一遍涉及的命令、路径、默认值在源码里确实如此。
- 测试未通过时先判定是实现缺陷还是断言错误，不得为让断言通过而在生产路径新增分支。
- 同一语义的归一、去重、校验只在一处实现（域名归一在 `suffixTarget` / `normalizeHost`，规则行去重在引擎 `seen`），其他层不重复实现，也不在注释里把下层保障写成自己的。

## 配置工具包（kit）发布纪律

完整发版与滚动 kit 规则以 `docs/RELEASE-CHECKLIST.md` 第 4、7 节为准；本文件只列硬约束。

- 正式发版的 kit 由 release workflow 一条链生成：本地生成 kit（`KIT_NO_PUBLISH=1`，唯一 `KIT_OUT`）→ `build.py kit` → `build.py dist` → dist 自洽硬闸门 → `check-kit-dist` → 采集发布前线上基线（genkit 上传前硬门禁）→ 保存发布前基线 artifact → 上传同一批 kit 字节到 genkit（`KIT_PUBLISH_FROM_OUT=1`，不重打包）→ `check-kit-sync` → 提交 dist → Release → 所有发布制品一致性对账（`verify-current`）→ CF 对账 → CF↔genkit `--remote` 终验；不得只更新 genkit 或 dist 一边。
- 配置工具包的滚动 release 在独立仓库 `OpenWrt-MTUN-XD/genkit`（tag `genkit`）；主仓库 Release 只放正式版本。
- **滚动 kit 不属于正式发版**：不更新 `APP_VERSION` / `PKG_VERSION`，不产生主仓库 tag/Release。确需滚动更新 genkit + dist 时，必须**单独获得用户明确授权**：同一受控批次（记录批次标识，主仓库可用 workflow run ID 或自定义批次号）内先后完成 genkit 与 dist 全量更新并逐项对账；跨仓库不具备技术上的绝对原子事务，任一侧失败或未完成对账均不得宣布完成，必须保留批次标识、已完成步骤与恢复记录；不得只改一边或提交半更新 `dist/index.html` / `SHA256SUMS`。滚动 kit 只遵守窗口 B 的停止、禁手工补件与批次记录原则，不套用正式发版 §6.1 `LOCKED` / `force` 恢复表；当前仓库无滚动 kit 专用自动发布/恢复入口，半完成时停止回报，禁止临时手工上传 genkit 或手改/提交 `dist/` 拼凑恢复，须走正式 CI 发版链路恢复（当前正式版已 `LOCKED` 时递增新 patch）。
- **本地 `make-router-kit` / `build.py kit` 只允许写入临时 OUT 目录做验证**（如 `$(mktemp -d)/mihomo-deploy`；门禁冒烟用 `mktemp -d` 下 `mihomo-deploy` 并 `trap` 清理，不写死固定路径）；`build.py dist` 固定写入仓库 `dist/`，**本地禁止运行**。禁止把 `build.py kit` 指向仓库 `dist/` 后提交，禁止手工把 kit 复制进 `dist/`，禁止单独提交 `dist/index.html` 或 `SHA256SUMS` 的部分更新。仓库 `dist/` 只能由 release workflow 在完整闸门通过后提交。
- CI 的 test job 不做「源码 vs dist」kit 闸门；该闸门只在 publish 内（fresh kit 对刚生成的 dist）执行。kit 字节受 zlib 等环境影响，本地与 CI 产物不保证逐字节一致，跨环境核对以 CI 产物为准。
- kit 内文本只允许 LF；版本戳与内容指纹必须稳定；打包末尾保留 `\r` 断言兜底。
- 正式发布 `tag` 固定正式版本的源码输入（非 dist 源码树）；字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见手册 §7）。滚动 kit 不随旧 tag 冻结：`dist/` 里的 kit 随发布更新。

## 下载与安全

- 核心、面板下载必须校验 GitHub Release 官方 SHA-256。
- CF Worker 的 `/gh` / `/gh-api` 只允许 MetaCubeX（mihomo / metacubexd / meta-rules-dat）与本仓库（OpenWrt-MTUN-XD/OpenWrt-MTUN-XD，仅用于维护中心比对套件版本）的 Release 资产与元数据；只放行 GET / HEAD，路径限 `releases/latest`、`releases/download/...`、API `releases...`，不得扩大成通用 GitHub 反代。
- 不得把 SSH 密码、面板密码、工具密码或 token 写入仓库、日志或命令输出。
- 真机命令如必须使用密码，应从环境变量读取，不能记录到持久文件。
- `config.yaml` 是用户正在运行的配置。安装、升级、修复默认不得覆盖；只有明确执行“载入配置文件”或用户要求时才修改。
- 写盘前必须用 `mihomo -t` 校验，失败不得替换现有配置；替换失败要回滚。

## 卸载约定

- `mtun-xd uninstall` 默认保留配置、工具密码和 GEO。
- 交互终端才询问是否 purge；非交互默认保留。
- 彻底删除使用 `mtun-xd uninstall --purge`。
- 包管理器直接卸载（`apk del` / `opkg remove`）也必须保留用户配置。
- 卸载输出固定为 1/4 到 4/4；包管理器输出收进日志。
- 卸载时会还原 MTUN-XD 自己接管的 80 与 uhttpd 监听；外部 / 系统的 HAProxy 实例和 /etc/haproxy.cfg 不动。
- **新增写盘路径必须同时进卸载清单**：脚本新建的文件、目录、软链、临时文件、状态标记，都要加进 `uninstall_all` 的清理语句，并在 `tests/test_package.py` 补一条断言。只加功能不加清理，视为未完成。
- **清单以「实际会写」为准，不以「目录会顺带删掉」为准**：落在被 `rm -rf` 的目录内的不必单列；落在该目录外的（`/www/cgi-bin`、`/tmp`、`/etc` 根、`/etc/nginx/conf.d`）必须单列。
- **状态文件丢失也要能收尾**：固件刷掉登记、装到一半被打断时，卸载要能按已知路径把残留（软链、locations、临时文件）清掉，不能只在「状态文件存在」时才动手。
- **shell 改动涉及路径 / 管道时必须实际运行**：`sh -n`、`git diff --check` 和静态断言都发现不了续行断裂、引号错位、`tr` 吃字符。改动后要用假数据或真机跑一次；行尾双反斜杠护栏保留。

## 80 端口路由规则

能力检测优先于固件版本号：

1. uhttpd 支持 `Proxy raw stream`：使用原生 `proxy_prefix`。
2. nginx 已占 80：使用 `deploy/mihomo-kwrt-nginx.sh`。
3. uhttpd 不支持且 80 可用：`deploy/mihomo-haproxy.sh` 启动**独立的** HAProxy 实例（独立 cfg / PID / init），mihomo 路径转 9090，其余 LuCI 转 uhttpd:8080；已有外部 HAProxy 时共存，不覆盖其配置。
4. 都无法使用：明确提示直连 mihomo 端口，不能误报“已挂载”。

已知固件差异：

- iStoreOS 24.10.7：uhttpd 没有原始流代理，需要 HAProxy 回退。
- iStoreOS 24.10.8：恢复原生 `Proxy raw stream`，应自动从 HAProxy 迁回 uhttpd。
- iStoreOS 25.12 等新版本：原生能力可用。

HAProxy 方案必须：

- 备份原 uhttpd 监听；HAProxy 使用独立配置，不备份也不覆盖 `/etc/haproxy.cfg`。
- 按原始 `listen_http` 生成 bind，不擅自扩大到 `0.0.0.0` / `[::]`。
- 健康检查 `/`、`/ui/`、`/version`，并按实际 bind 地址探测。
- 失败自动回滚；回滚后确认 80 恢复，失败则保留快照。
- 已有外部 HAProxy 时走独立实例共存；80 被外部实例占用则拒绝接管。
- `expose off` / 卸载只停自己的实例并还原 uhttpd，外部 HAProxy 不动。

开机已有 `/etc/init.d/mtun-xd-selfcheck`，每次只运行一次 `selfcheck`。不要在 `expose ensure` 外层再新增第二个开机定时器。自检中 80 路由收敛必须幂等，并尊重 `expose off` 标记。

## 真机验证

触发范围：安装、升级、卸载、包脚本、LuCI 页面、配置工具/配置生成、80 端口路由或运行时行为；按改动范围执行对应测试设备验收，未验证项如实注明，不把未执行写成通过。

未验证项必须逐项记录：发布记录「真机未验证项」不得留空（无则写「无」），不得以「未验证」或空白替代。

真机变更前后至少记录：

- 固件发行版和 revision
- 套件 / 核心 / 面板版本
- 内核进程与 `/version` 状态
- `config.yaml` 哈希
- 工具密码是否保持不变（不打印明文）
- 磁盘空间

修改 80 路由时还要记录：

- `uci show uhttpd.main`
- 实际监听端口
- `/`、`/ui/`、`/version` 状态码
- 服务开机自启状态
- 回滚文件位置

真机操作要求：

- 先备份再切换端口或服务。
- 自动健康检查失败必须恢复原配置。
- 不因无关的小改动重启内核。
- 测试完成后恢复路由器到正常运行状态。
- 临时备份在确认成功后清理。

## 发布流程

**唯一权威执行手册：`docs/RELEASE-CHECKLIST.md`**（逐项命令、闸门顺序、失败处理与发布记录模板均以它为准）。以下只列摘要与高风险约束。

1. 只有用户明确说「发」才更新版本号。按 SemVer 更新 `APP_VERSION`（`vX.Y.Z`，无 +build）、`PKG_VERSION`（`X.Y.Z`）、`CHANGELOG.md` 及相关版本/测试计数，写入同一个 **source release commit**；本地 release commit **不带 `dist/`**，不改写历史 tag。
2. 完成 RELEASE-CHECKLIST 第 2 节本地门禁：**A 类本地跨平台必跑**逐项执行并通过（含 `test_package.py --strict`、`test_release_baseline.py` 等）；**B 类 Linux / CI 套件**按第 2 节口径在 Linux / WSL / Docker 环境执行，原生 Windows Git Bash 不作本地必跑，未执行如实记录并以 CI test 全过为准。A/B 与发版提交内容核验以独立子 shell 执行（`set -euo pipefail`）；source release commit 提交后、push 前核验 HEAD 不含 `dist/` 且 `origin/main..HEAD` 未混入基线脚本 / 测试（基线脚本改动先独立普通修复合入 `main`）。本地不生成/修改仓库 `dist/`、不建 tag、不建 Release、不传附件；不手动 `git tag` / `git push --tags`。发布前用 `tools/check-release-baseline.py snapshot` 把远端 tags、上一版 Release 六字段与 main 的 `dist/latest.txt` / `SHA256SUMS` 写入 `/tmp` 基线 JSON（不进仓库；JSON 绑定 `tool_sha256`，脚本变更后需用当前脚本重新 `snapshot`）。
3. `git push origin main` → release.yml：`prepare`（版本 / LOCKED 判定 / force 边界 / HEAD 与已有 tag 前置校验，已有 tag 含非 dist 源码树一致性 `git diff --quiet "$TAG_SHA" HEAD -- . ':!dist'`；`LOCKED` 但 `DIST` 不一致时 force=false/true 均在 prepare 失败）→ `test`（自含 ci.yml test job 全部必跑项，含 `test_package.py --strict`、`test_release_baseline.py` 与独立临时 OUT + `trap` 清理的 kit 冒烟）→ `build-ipk` / `build-apk` → `published_check`（半发布仅 force=true 可补缺）→ `publish`。
4. `publish` 顺序：本地生成 kit（`KIT_NO_PUBLISH=1`，唯一 `KIT_OUT`）→ `build.py kit` → `build.py dist` → **dist 自洽硬闸门** → `check-kit-dist`（本地提交前闸门，线上零改动）→ 采集发布前线上基线（genkit 上传前硬门禁）→ 保存发布前基线 artifact（上传 genkit 前完成）→ 上传同一批 kit 字节到 genkit（`KIT_PUBLISH_FROM_OUT=1`，不重打包、不清空 OUT、不写 dist）→ `check-kit-sync`（dist ↔ genkit）→ bot 提交 `dist: vX.Y.Z`（与 source release commit 分开的**第二次提交**，提交只含 `dist/`；无变化不创建 commit）→ 建 tag / GitHub Release（先前用 `gh api` 记录运行前 tag 是否存在及 commit SHA；正常新发 tag 指向 bot dist commit，其非 dist 源码树与 source release commit 完全一致；已存在 tag 不移动，记录完整 commit SHA 并确认通过 prepare 非 dist 树校验；已有 Release 只补缺失附件，不 PATCH/DELETE/重传同名附件）→ 制品一致性对账（**所有发布**：正文 sha、附件列表、核心包 digest、tag 指向，`verify-current`）→ **CF 线上对账（无条件）** → **CF ↔ genkit `--remote` 终验** → Telegram。提交前闸门失败不得提交 dist / 建 Release；基线采集 / artifact 门禁失败不得上传 genkit（窗口 A）。
5. 成功后 `git pull --ff-only` 同步 bot 的 `dist:` 提交；确认 CI 的 `制品一致性对账` 步骤（`verify-current`，所有发布执行）与 `CF 线上对账`、`CF ↔ genkit 线上同源终验` 步骤均通过；按 RELEASE-CHECKLIST 第 5 节核对 dist、Release/tag、CF 与 genkit 同源；用 `python3 tools/check-release-baseline.py verify --baseline "$BASE/release-baseline.json" --new-tag vX.Y.Z` 自动核对历史 tag 零变动、上一版 Release 六字段零变动、main `latest.txt` 与基线版本保留包（成功打印「✔ 历史 tag、上一版 Release 与保留 dist 包对账通过」并 exit 0；本地 `verify` 只负责历史完整性，不单独检查新 tag）；记录 dist commit、workflow run 与发布批次标识。
6. 失败处理按窗口 A / B（完整四行恢复判定见 RELEASE-CHECKLIST §6.1）：**窗口 A**（进入 `上传同一批 kit 字节到 genkit` 步骤之前：test / build / 本地 kit 生成 / 本地 dist 与 `check-dist-consistency` / `check-kit-dist` 等本地闸门失败，以及 CI `采集发布前线上基线` / `保存发布前基线 artifact` 步骤失败——均在 genkit 上传之前，远端 main SHA 不匹配阻断也在此列）线上零改动，修复后同一版本 `force=false` 正常触发；**窗口 B** 自 genkit 上传操作开始起计算（`publishKit` 先删旧附件再逐个上传，因此 `上传同一批 kit 字节到 genkit` 步骤的上传命令本身报错/超时/部分上传/结果不明，以及随后 `同源闸门（dist ↔ genkit）` / 提交 dist / 建 Release / 制品对账 / CF / `--remote` 任一失败都属 B；仅当本次 CI run 的 `pre-upload-state-<run_id>-<run_attempt>` artifact `complete=true`，且失败后只读复测与 artifact 逐项一致、当前实时远端 main SHA 仍等于基线 `main_dist.commit_sha` 时，才可按窗口 A 入口处理，否则按窗口 B；原始失败窗口仍记 B；本地 `pre-upload-state.json` 仅供 §8 记录，窗口 B 例外只以 CI artifact 判定）。窗口 B 立即停止回报，记录 run ID、批次标识与各线上对象状态/摘要；严禁手工上传 genkit / 改 dist / 建 Release / 改 tag 或「Re-run failed jobs」。恢复入口：`DIST != v$VERSION` 且 `HAS_TAG=0` 且 `HAS_REL=0` 的纯 genkit 先行变更经用户确认用 `force=false` 正常流程（`force=true` 会被 `prepare` 判全新未发布拒绝）；未锁定半发布经用户明确同意用 `force=true` 且须过 `prepare` / `published_check` 校验；`LOCKED` 且 `DIST == v$VERSION` 仅 CF/`--remote` 未过时只读复查；`LOCKED` 但 `DIST != v$VERSION` 只能递增新 patch。`force`（仅未锁定半发布且用户明确同意；`force=true` 时已完整发布 / 全新未进入均被 `prepare` 拒绝——纯 genkit 先行、无 tag/Release 且 DIST 未同步用 `force=false`；`LOCKED` 但 `DIST` 不一致时 force=false/true 都失败，只能递增新 patch）、滚动 kit 受控批次（跨仓库非原子，见第 7 节）与发布记录模板以 RELEASE-CHECKLIST 第 6/7/8 节为准；已发布版本如需修复只能递增 patch。CF 对账或 `--remote` 终验失败但 Release/tag/核心包已齐时不要用 `force` 或「Re-run failed jobs」重跑整个 publish，改用只读 `check-cf-release.py` 与 `sh tools/check-kit-sync.sh --remote` 复查，制品有错发新 patch。不要在 `dist/` 与 Release 不一致时宣称发布完成。

- `force=true` 的未锁定半发布在写 `release=true` 前必须通过 prepare 的 Git/tag 前置校验：HEAD == 远端 main；已有 tag 需解引用到 commit、commit 可读、是 HEAD 祖先、tag 处 `APP_VERSION` / `PKG_VERSION` 精确正确、`install.sh` 与 HEAD 一致，并通过严格非 dist 源码树一致性 `git diff --quiet "$TAG_SHA" HEAD -- . ':!dist'`（返回 1 或 >1 均失败）；任一失败在创建任何 Release/产物前 exit 1。不要求 tag 等于尚未生成的 bot dist commit：正常 `dist: vX.Y.Z` 只改 `dist/`，非 dist/ 源码树一致即保证 `install.sh`、openwrt 包与 generator 构建输入来自同一源码树；字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见手册 §7）。
- **`LOCKED` 但 `DIST` 不一致**（已发布制品与 main dist 指针不一致）：`force=false` 与 `force=true` 均在 `prepare` 失败；不得同版本恢复或强推改写 dist/tag/Release，停下排查 main 历史 / 外部改动后递增新 patch（或经用户单独批准的非发布基础设施排查，但不得改写已发布制品）。
- `release.yml` test job 自含 `ci.yml` test job 的全部必跑项（kit 冒烟使用独立临时 OUT + `trap` 清理；worker、shell/core 回归、apply_net、rootfs DoH、发布状态机与基线对账回归等），由 `tests/test_package.py` 的 CI→release 静态断言同步（匹配 `tests/test_*.py`，含 `tests/test_release_baseline.py`）；`python3 tests/test_package.py --strict` 下任何 `SKIP` 直接失败，`ubuntu-latest`（有 node/sh）必须 0 SKIP；本地通过不代替 CI，CI 通过不代替真机验收。
- 所有发布（正常与 force）都执行 `制品一致性对账` 步骤（`verify-current`：tag 解引用与 expected SHA、Release 存在且 `tag_name` 相符、draft 为 false、prerelease 与版本后缀匹配（正式版 false，不传 `--allow-prerelease`；`-alpha.N` / `-beta.N` / `-rc.N` 预发布 true，须显式带 `--allow-prerelease`，CI 按 `VERSION` 是否含 `-` 自动传 `PRE_ARGS`）、两核心包 digest，digest 为空则下载实算），随后 CF 对账与 `--remote` 终验；Job summary 正常标题为 `## 发布制品一致性对账`，force 为 `## 人工授权恢复（force）对账`，正常发布不得写「人工强制重跑」。`tag` 固定正式版本的源码输入（非 dist 源码树）；字节级产物以当次 CI 构建结果及其 SHA-256 为准；滚动 kit 不随旧 tag 冻结。
- `release.yml` 使用 `concurrency.group: release-main`、`cancel-in-progress: false`：同一 group 最多同时存在 1 个运行中任务与 1 个排队任务；新 push 可能替换尚未开始运行的排队任务（不会替换正在运行的任务）；禁止上一个正式发版未完成前推送下一个 source release commit 或连续堆积发版提交；若排队任务被替换，须核对最终实际执行的 commit SHA 并写入发布记录；自基线采集 / source release 推送起至发布完成或明确失败前，禁止推无关提交或手动运行 Firmware Release Asset（会 --clobber 写目标 Release 附件）/ 滚动 kit 等改动线上 Release、genkit 或 dist 的任务（冻结规则，CI 另以 pre-upload 门禁对账远端 main SHA == source commit）。运行中的 Release workflow 禁止手动 Cancel（GitHub 页面或 `gh run cancel`），确需中止先获用户明确同意并记录状态。
- `force` 授权与恢复前 tag 必须留痕：记录授权时间 / 原话摘要、恢复前 tag 完整 commit SHA（无 tag 填「不存在」）、`prepare` 非 dist 树校验结果；`force=false` 记「无（force=false）」。发布记录须填写实际测试 commit 与 `test_package --strict` 实际通过项数 / SKIP 数（必须为 0）、基线 JSON 路径、发布批次标识与真机未验证项（逐项列出，无则「无」，不得留空）；正常发布不写「人工强制重跑」。

- 包格式先看魔数再拆，别按扩展名假设：
  - `.apk`（SDK 25.6 产出）为 apk v3，`ADBd` 魔数 + raw deflate，不是 tar.gz；版本读 `.PKGINFO` 的 `pkgver`。
  - `.ipk`（SDK 24.10 产出）为 gzip 包裹的 tar，不是 ar；版本读 control 的 `Version`。
  - 判断方式：`file <包>`，`ADBd` 走 apk v3 结构，`1f 8b` 走 gzip 解压后读 tar。

不要手工跳过失败的 Actions，也不要在 `dist/` 与 Release 不一致时宣称发布完成。

## 上游边界

- Mihomo / MetaCubeXD 的 issue 先判断是否真实、是否已修复、是否影响本项目。
- 用户只是询问上游 issue 时，不修改生成器或本仓库。
- 不得把上游尚未发布的能力写进生成器配置。
- 需要验证上游结论时，优先查官方源码、提交和 Release；引用准确版本。

## 完成标准

一个任务只有在以下条件满足时才算完成：

- 请求的行为已经实现，不只是写了说明。
- 相关自动化测试通过。
- 文档、版本和发布产物没有漂移。
- 真机任务已恢复到正常运行状态。
- 最终回复说明实际结果、验证证据、剩余风险和是否已发布。
