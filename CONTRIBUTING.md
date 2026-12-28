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
- 不要在 PR 里改 `APP_VERSION` / `PKG_VERSION` —— 版本号由维护者在发版时统一按 SemVer 更新，MTUN-XD 套件与配置工具共用一个版本号（见 `AGENTS.md`）。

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

## 代码约定（摘自 AGENTS.md）

- `package/`、`install.sh`、`control/`、`deploy/`、`generator/` 有行为变化时，发版前才按 SemVer 更新版本号与 CHANGELOG；配置工具不单独设版本；
- 文件保持 **LF**，面向路由器的文本一律 UTF-8；
- Shell 用 POSIX / BusyBox ash，不要用 Bash 专属语法；
- 用户可见输出统一 `▶ / ✔ / ⚠️ / ✘`；
- 写盘前必须 `mihomo -t` 校验，失败不得替换现有配置；
- 不得把密码、token、私钥写进仓库、日志或命令输出。

---

## 发布（维护者）

完整执行步骤、命令、本地门禁、失败恢复与发布记录以 [docs/RELEASE-CHECKLIST.md](docs/RELEASE-CHECKLIST.md) 为**唯一权威手册**；版本格式与产物说明见 [发布与校验](docs-site/reference/release.md)。本节只列维护者边界，不复制执行细节。

- **授权边界**：只有用户明确说「发」才启动正式发版；滚动 kit 更新须单独获得用户明确授权。贡献者在 PR 中不得修改 `APP_VERSION` / `PKG_VERSION`，不得提交仓库 `dist/`，不得手动创建 tag 或 Release。
- **两次提交与制品不可变**：维护者提交的 source release commit（源码 / 版本 / CHANGELOG / 文档 / 测试）与 CI bot 的 `dist: vX.Y.Z` 提交分开，前者不含 `dist/`，也不混入基线脚本 `tools/check-release-baseline.py` / `tools/capture-pre-upload-state.py` 及 `tests/test_release_baseline.py`（这些改动须先作为普通修复独立合入 `main`）。已发布 tag / Release 永不改写，缺陷递增新 patch；本地 `make-router-kit` / `build.py kit` 只写独立临时 OUT 验证。
- **测试门禁**：按手册 §2 的 A 类（本地跨平台必跑）与 B 类（Linux / CI 必跑，原生 Windows Git Bash 不作本地必跑，以 CI test 全过为准）口径执行；`test_package.py` 必须 `--strict` 且 0 SKIP。
- **恢复与失败纪律**：`force=true` 边界与 `prepare` 前置校验、窗口 A / B 物理定义与窗口 B 采用窗口 A 入口的 CI artifact 条件、`LOCKED` 状态处理、基线采集后的并发冻结规则，全部按手册 §4 / §6 执行（此处不重复矩阵）。失败一律停止如实记录，严禁手工上传 genkit、手改/提交 `dist/`、手改 tag / Release，或在 GitHub 页面「Re-run failed jobs」重跑整个 `publish`。
- **滚动 kit 边界**：滚动 kit 不属于正式发版状态机，不套用 `LOCKED` / `force` 恢复表；跨仓库更新非原子，按手册 §7 的受控批次与恢复边界执行，禁止手工拼凑恢复。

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
