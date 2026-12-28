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

# 打包 + 可复现性 + 安装脚本自检（需要 Python 3.8+）
python tests/test_package.py

# Shell 语法
sh -n install.sh
sh -n package/usr/sbin/mtun-xd

# 精简 BusyBox / 缺 applet 模拟回归（无需实体机）
sh tests/test_compat_env.sh

# 载入配置 revision 乐观锁与写锁回归（临时 BASE，不碰 /etc/mihomo）
sh tests/test_apply_revision.sh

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
python tests/test_package.py
```

说明：`deploy/lib/mtun-lock.sh` 是共享锁的唯一源码，构建期由
`tools/sync-lock.py` 注入 `install.sh` 与 `package/usr/sbin/mtun-xd`；
`deploy/lib/`、`tools/`、`tests/` 都不进入安装包，也不需要卸载清理。
P1E 证书夹具在 Git Bash / MSYS2 下会自动处理 openssl 路径转换，缺
`jq` 时 P1 DoH 测试会明确 SKIP，而不是伪装成通过。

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
  → prepare：版本 / LOCKED 与 force 边界 / HEAD 与已有 tag 前置校验
  → test：生成器单测 + kit 冒烟 + worker + shell/前端/core 回归 + rootfs DoH
          + YAML/copy/docs + sync-lock + test-env + compat/apply-revision/apply-net
          + 发布状态机回归 + 打包自检 + 工作区洁净
  → build-ipk ∥ build-apk → published_check（半发布仅 force=true 可补缺）
  → publish：
      make-router-kit（KIT_PUBLISH=1，并发 genkit）
        → build.py kit → build.py dist
        → dist 自洽硬闸门 → check-kit-dist → check-kit-sync
        → bot 提交 dist: vX.Y.Z（第二次提交）→ 建 tag / GitHub Release（已有 Release 只补缺）
        → force 专属正文/附件/核心包摘要对账 → CF 线上对账（无条件）→ Telegram
  → 发布后：git pull --ff-only 同步 bot dist 提交并验收
```

- **source release commit 与 CI bot 的 `dist: vX.Y.Z` 提交是两次提交**；本地 release commit 不带 dist。
- 不手动 `git tag` / `git push --tags` / 建 Release；已发布 tag/Release 永不改写，已发布版本有问题只能发新 patch。
- 只有未锁定的半发布状态、且用户明确同意时，才可用 `workflow_dispatch(force=true)` 只补缺、不覆盖；已完整发布（tag + Release + 两个核心包齐全）或全新未进入发布流程时 `force=true` 会在 `prepare` 被拒绝，已发布版本只能发新 patch。已有 tag 的 `force` 恢复还必须通过 `HEAD == 远端 main`、tag 祖先/版本/`install.sh` 校验，失败在 prepare 停止且不建任何 Release/产物。CF 对账失败但 Release/tag/核心包已齐时，不用 force、不要用「Re-run failed jobs」重跑整个 publish，改用只读 `check-cf-release.py` 复查。
- `release.yml` test job 自含 `ci.yml` test job 的全部必跑项（kit 冒烟、worker、shell/core 回归、rootfs DoH 等），`test_package.py` 的 CI→release 静态断言会检查；`test_package.py` 出现 `SKIP:` 不得算通过。运行中的 Release workflow 禁止手动 Cancel（`concurrency.group: release-main`、`cancel-in-progress: false`），确需中止先获用户明确同意并记录状态。
- 本地 `make-router-kit` / `build.py kit` 只允许写入临时 OUT 做验证；禁止只跑 `build.py kit` 后提交半更新 `dist/index.html` / `SHA256SUMS`。滚动 genkit + dist 必须单独获得用户授权并同批原子更新（见手册第 7 节）。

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
