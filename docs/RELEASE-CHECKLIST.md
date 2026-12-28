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
- [ ] GitHub 同一 `concurrency.group` 最多同时存在 1 个运行中任务与 1 个排队任务；新 push 可能替换尚未开始运行的排队任务（不会替换正在运行的任务，因 `cancel-in-progress: false`）；禁止上一个正式发版未完成前推送下一个 source release commit 或连续堆积发版提交；若排队任务被替换，必须核对最终实际执行的 commit SHA 并在发布记录中写明。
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

> **两次提交：** 本地只提交 source release commit（不含 `dist/`）；CI 发布成功后会由 bot 再提交一次 `dist: vX.Y.Z`（只允许修改 `dist/`，其中含 `dist/install.sh`；若提交范围出现非 `dist/` 文件则拒绝 push）。不要把两者混成一次提交，也不要在本地预生成 bot 的 dist 提交。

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

所有基线文件只写 `/tmp`（Windows Git Bash 可用 `$TEMP`），**不放进仓库、不弄脏工作区**；历史基线由 `tools/check-release-baseline.py` 生成，供 §5.2 自动对账（纯 Python 3 标准库 + git，不依赖 `gh` CLI；Git Bash 与原生 PowerShell 均可运行）。

**工作区状态时间点（`git status --short` 的硬口径）：**

| 时间点 | `git status --short` 要求 |
| --- | --- |
| ① 修改版本/文档尚未提交 | 仅允许本次预期文件变更 |
| ② `chore(release): vX.Y.Z` source release commit 提交后 | 必须完全干净 |
| ③ 本地门禁全部执行后 | 必须完全干净（除 `/tmp` 基线文件外，仓库零变更） |
| ④ CI test job 结束后 | 由 workflow 最后的洁净检查保证完全干净 |
| ⑤ 同步 bot `dist: vX.Y.Z` 提交后 | 必须完全干净 |

**Git 基线（跑本地门禁前记录，§8 的测试结果绑定此 commit）：**

- [ ] 当前分支必须为 `main`；记录 `git rev-parse HEAD` 与 `git rev-parse origin/main`；source release commit 尚未推送时，说明本地领先 origin/main 的预期提交数（通常为 1，即 source release commit），并记录 `git rev-list --count origin/main..HEAD`。
- [ ] 按上表①核对 `git status --short`；本地门禁全部跑完后，再次确认 `git rev-parse HEAD` 未变且工作区符合③；若源码或测试在测试期间发生变化，必须重跑受影响门禁并重新记录基线。

**历史基线（推送 source release commit 前记录到 /tmp，供 §5.2 自动对账）：**

- [ ] 用脚本快照历史基线：远端 tags（含 annotated tag 的 `refs/tags/<tag>` 与 `^{}` 解引用行）、上一版 Release 规范化六字段（`tag_name` / `published_at` / `draft` / `prerelease` / `body_sha256` / `assets`）、当前 main 的 `dist/latest.txt` 与 `SHA256SUMS`；`--out` 自动创建父目录。
- [ ] `PREV_TAG` 取发布前 `dist/latest.txt` 的值（例：发 `v1.2.5` 时上一版为 `v1.2.4`）。
- [ ] 基线 JSON 绑定脚本身份（`tool_sha256` 记录生成时脚本自身的 SHA-256）；快照后脚本若再改动，旧基线 `verify` 会因身份不一致而失败，必须用当前脚本重新 `snapshot` 后再对账。
- [ ] 不再手抄 `gh release view`、手算正文 SHA 或手写 `diff -u` 对比基线；基线只写 `/tmp`、不进仓库、不弄脏工作区。

```sh
( set -euo pipefail

BASE=/tmp/mtun-release-baseline-$(date +%Y%m%d-%H%M%S)
mkdir -p "$BASE"
git branch --show-current | grep -qx main
git rev-parse HEAD | tee "$BASE/head.txt"
git rev-parse origin/main | tee "$BASE/origin-main.txt"
git rev-list --count origin/main..HEAD | tee "$BASE/ahead-count.txt"
git status --short | tee "$BASE/git-status-before.txt"
PREV_TAG=$(cat dist/latest.txt)   # 发布前 dist/latest.txt 的值，例：v1.2.4（发 v1.2.5 时）
python3 tools/check-release-baseline.py snapshot --prev-tag "$PREV_TAG" --out "$BASE/release-baseline.json"
printf '基线目录：%s\n' "$BASE"
)
# 子 shell 内 BASE 不会保留在当前终端：记下上面打印的基线目录，§5.2 重新赋值 BASE=<该目录>。
# 原生 PowerShell 没有 /tmp 与 grep：目录改用 $env:TEMP 下的路径，python3 改用 py -3，
# 并把 PREV_TAG 用 (Get-Content dist/latest.txt).Trim() 读取。
```

**发布前线上状态精确基线（窗口 A 例外核对用，纯标准库只读采集，不依赖 gh CLI）**

须在开始发布前、最晚在 genkit 上传操作开始前执行；`$TAG` 设为本次目标 tag（如 `v1.2.5`），`$BASE` 与前面基线同一目录。须在仓库根目录执行（块内用 `git fetch origin main` 拉取最新远端引用，再用 `origin/main` 读取 dist，不用本地 HEAD）。该块只做只读 GET 与 `git fetch origin main`（仅更新本地远端跟踪引用），不写 GitHub、不改工作区；结果写入 `$BASE/pre-upload-state.json`，供 §6.1 窗口 B 例外判定与 §8 记录使用。

```sh
( set -euo pipefail
  : "${BASE:?请先设置 BASE 目录}" "${TAG:?请先设置目标 TAG，如 v1.2.5}"
  git fetch origin main
  python3 - "$BASE/pre-upload-state.json" "$TAG" <<'PY'
import hashlib, importlib.util, json, os, re, subprocess, sys, urllib.error, urllib.request

sys.dont_write_bytecode = True
out_path, target_tag = sys.argv[1], sys.argv[2]

spec = importlib.util.spec_from_file_location('crb', os.path.join('tools', 'check-release-baseline.py'))
crb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(crb)

SHA256_HEX = re.compile(r'^[0-9a-f]{64}$')
SHA1_HEX = re.compile(r'^[0-9a-f]{40}$')
valid_sha256 = lambda v: isinstance(v, str) and SHA256_HEX.match(v) is not None
valid_git_sha = lambda v: isinstance(v, str) and SHA1_HEX.match(v.lower()) is not None
valid_asset_digest = lambda a: (
    isinstance(a, dict) and isinstance(a.get('digest'), str)
    and a['digest'].lower().startswith('sha256:')
    and valid_sha256(a['digest'].split(':', 1)[1].lower())
)

headers = {'User-Agent': 'mtun-pre-upload-baseline', 'Accept': 'application/vnd.github+json'}
tok = os.environ.get('GITHUB_TOKEN') or os.environ.get('GH_TOKEN')
if tok:
    headers['Authorization'] = 'Bearer ' + tok

def http_get(url, accept=None):
    h = dict(headers)
    if accept:
        h['Accept'] = accept
    h['Cache-Control'] = 'no-cache'
    h['Pragma'] = 'no-cache'
    req = urllib.request.Request(url, headers=h)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read()

sha = lambda b: hashlib.sha256(b).hexdigest()
origin_main = subprocess.run(['git', 'rev-parse', 'refs/remotes/origin/main'],
                             capture_output=True, text=True, check=True).stdout.strip().lower()
git_show = lambda rel: subprocess.run(['git', 'show', 'refs/remotes/origin/main:' + rel],
                                      capture_output=True, check=True).stdout
main_latest = git_show('dist/latest.txt')
main_sums = git_show('dist/SHA256SUMS')
cf_latest = http_get('https://mtun-xd.wxcircle.top/latest.txt', 'text/plain')
cf_sums = http_get('https://mtun-xd.wxcircle.top/SHA256SUMS', 'text/plain')

genkit_rel = json.loads(http_get('https://api.github.com/repos/OpenWrt-MTUN-XD/genkit/releases/tags/genkit').decode('utf-8'))
by_name = {a['name']: a for a in genkit_rel.get('assets', [])}
genkit_files = {}
for fn in ('generator.sh', 'mihomo-deploy.tar.gz', 'mihomo-deploy.zip'):
    a = by_name.get(fn)
    d = (a or {}).get('digest') or ''
    genkit_files[fn] = d.split(':', 1)[1].lower() if d.lower().startswith('sha256:') else None

repo = os.environ.get('BASELINE_REPO', 'OpenWrt-MTUN-XD/OpenWrt-MTUN-XD')
tag_state = {'exists': False, 'commit_sha': None, 'object_type': None}
try:
    ref = json.loads(http_get('https://api.github.com/repos/%s/git/ref/tags/%s' % (repo, target_tag)).decode('utf-8'))
    o = ref.get('object') or {}
    otype, obj_sha = o.get('type'), o.get('sha')
    depth = 0
    while otype == 'tag' and depth < 10:
        obj = json.loads(http_get('https://api.github.com/repos/%s/git/tags/%s' % (repo, obj_sha)).decode('utf-8'))
        o = obj.get('object') or {}
        otype, obj_sha = o.get('type'), o.get('sha')
        depth += 1
    tag_state = {'exists': True, 'commit_sha': obj_sha.lower() if otype == 'commit' and isinstance(obj_sha, str) else None,
                 'object_type': otype}
except urllib.error.HTTPError as e:
    if e.code != 404:
        raise

rel_state = {'exists': False, 'tag_name': None, 'name': None, 'draft': None, 'prerelease': None,
             'published_at': None, 'body_sha256': None, 'assets': {}}
try:
    rel = json.loads(http_get('https://api.github.com/repos/%s/releases/tags/%s' % (repo, target_tag)).decode('utf-8'))
    norm = crb.normalize_release(rel)
    norm['name'] = rel.get('name')
    raw_by_name = {a['name']: a for a in (rel.get('assets') or [])}
    norm_assets = {}
    for aname, ainfo in norm['assets'].items():
        merged = dict(ainfo)
        merged['state'] = (raw_by_name.get(aname) or {}).get('state')
        norm_assets[aname] = merged
    rel_state = {
        'exists': True,
        'tag_name': norm['tag_name'],
        'name': norm['name'],
        'draft': norm['draft'],
        'prerelease': norm['prerelease'],
        'published_at': norm['published_at'],
        'body_sha256': norm['body_sha256'],
        'assets': norm_assets,
    }
except urllib.error.HTTPError as e:
    if e.code != 404:
        raise

tag_complete = (not tag_state['exists']) or (
    tag_state.get('object_type') == 'commit' and valid_git_sha(tag_state.get('commit_sha'))
)
cf_complete = bool(cf_latest.decode('utf-8', errors='replace').strip()) and valid_sha256(sha(cf_sums))
main_complete = (valid_git_sha(origin_main) and bool(main_latest.decode('utf-8', errors='replace').strip())
                 and valid_sha256(sha(main_sums)))
if rel_state['exists']:
    rel_assets_ok = all(valid_asset_digest(v) for v in rel_state['assets'].values())
    rel_complete = (isinstance(rel_state['tag_name'], str) and isinstance(rel_state['name'], str)
                    and isinstance(rel_state['draft'], bool) and isinstance(rel_state['prerelease'], bool)
                    and bool(rel_state['published_at']) and valid_sha256(rel_state['body_sha256'])
                    and rel_assets_ok)
else:
    rel_complete = True

complete = (
    all(valid_sha256(v) for v in genkit_files.values())
    and tag_complete and cf_complete and main_complete and rel_complete
)
doc = {
    'complete': bool(complete),
    'genkit_sha256': genkit_files,
    'cf': {'latest_txt': cf_latest.decode('utf-8').strip(), 'latest_sha256': sha(cf_latest),
           'sha256sums_sha256': sha(cf_sums)},
    'main_dist': {'commit_sha': origin_main, 'latest_txt': main_latest.decode('utf-8').strip(),
                  'latest_sha256': sha(main_latest), 'sha256sums_sha256': sha(main_sums)},
    'target_tag': tag_state,
    'target_release': rel_state,
}
with open(out_path, 'w', encoding='utf-8', newline='\n') as f:
    json.dump(doc, f, ensure_ascii=False, indent=2)
    f.write('\n')
print('pre-upload-state.json complete =', doc['complete'])
PY
)
```

---

## 2. 本地发布前门禁

在仓库根目录执行。**命令块中不要用裸 `cd` 改变后续路径**；需要进入子目录时用子 shell。

> **必跑与信息项口径 / 本地与 CI 环境边界（A/B 两类）：**
>
> - **A. 本地跨平台必跑**：下方主命令块的 A 类项目在本机具备 Bun / Node / Python / sh 时直接执行，**均为必跑，无 SKIP 例外**；`tests/test_package.py --strict` 必须**完整全部项（以 `--strict` 退出码 0 且 0 SKIP 为准）**通过，`SKIP` 不算必跑通过，`--strict` 下出现任何 `SKIP:` 直接失败。`sh tools/check-shell.sh` 在缺少 ShellCheck 时由脚本内降级为 `sh -n` 并注明，不算整组未执行。仅 `sh tools/check-test-env.sh`（环境说明项）与 `P1E_NET!=1` 时的抓包子用例属于手册明确列出的信息项。
> - **B. Linux / CI 环境必跑**：B 类命令全部由 `ci.yml` 与 `release.yml` 的 `test` job 在 `ubuntu-latest` 强制执行，**CI 未全过一律禁止发版**，这是正式发版的硬闸门（`release.yml` 已自含全部 B 类步骤，`tests/test_package.py` 的 CI→release 静态同步断言保证不漂移）。本地仅在 **Linux / WSL（含真实 `python3` 与所需工具）或有 Docker 的环境**执行；**原生 Windows Git Bash 不作本地必跑**（实测 `subscription.test.sh` 与 `test_p1e_c4_tls.sh` 会因 WindowsApps `python3` 占位 stub 启动失败）。本地执行记录写「B 类 Linux 套件未在本地执行，以 CI test 通过为准」，**不得写成已通过，也不得用手工临时 `python3` shim 拼凑结果代替正式 CI**。
>
> **本地 A 类通过不代替 CI，CI 通过不代替 §5.4 真机验收。**

> `release.yml` 的 `test` job 必须自含 `ci.yml` test job 的全部必跑项（生成器单测、kit 冒烟、worker、shell/core 回归、apply_net、rootfs 预检与 DoH、发布状态机与基线对账回归、打包自检等），并保留 release 专属静态检查与工作区洁净检查；`tests/test_package.py` 的 CI→release 静态同步断言必须通过（同步匹配 `tests/test_*.py`，包含 `tests/test_release_baseline.py`）。这是 B 类在 CI 强制全过的保证。

```sh
( set -euo pipefail
# A. 本地跨平台必跑（独立子 shell；失败即非零退出，不被后续命令掩盖）

# 1) 生成器单测
(cd generator && bun test tests/unit)

# 2) kit 冒烟（干净独立临时目录，禁用发布；不写仓库 dist/）
OUT="$(mktemp -d)/mihomo-deploy"
trap 'rm -rf "$(dirname "$OUT")"' EXIT
(cd generator && KIT_NO_PUBLISH=1 bun scripts/make-router-kit.mjs "$OUT" && test -f "$OUT/mihomo-deploy.tar.gz" && test -f "$OUT/mihomo-deploy.zip")

# 3) worker 反代白名单
node worker/test.mjs

# 4) 打包 + 可复现性 + 安装脚本自检（严格模式：任何 SKIP 直接失败）
python3 tests/test_package.py --strict

# 5) 兼容模拟与 revision / apply-net 并发回归
sh tests/test_compat_env.sh
sh tests/test_apply_revision.sh
sh tests/test_apply_net.sh

# 6) 发布状态机与基线对账回归（离线 mock，不访问真实 GitHub）
python3 tests/test_release_gates.py
python3 tests/test_release_baseline.py

# 7) shell 语法与前端语法
sh tools/check-shell.sh          # 含全部 shell 的 sh -n；缺 ShellCheck 时脚本内降级并注明，不算整组未执行
node --check package/www/luci-static/resources/mtun-xd/common.js
node --check package/www/luci-static/resources/view/mtun-xd/panel.js
node --check package/www/luci-static/resources/view/mtun-xd/generator.js
node --check package/www/luci-static/resources/view/mtun-xd/upgrade.js

# 8) 静态一致性与共享锁
node tools/check-yaml-tokens.mjs
node tools/check-copy-integrity.mjs
node tools/check-docs-consistency.mjs
python3 tools/sync-lock.py --check
sh tools/check-test-env.sh          # 信息项：报告缺 jq/openssl/pgrep 等环境；本身退出 0

# 9) 工作区检查
git diff --check
git status --short
[ -z "$(git status --porcelain)" ]
)
```

**B. Linux / CI 环境必跑（单独子块；原生 Windows Git Bash 不作本地必跑）**

```sh
( set -euo pipefail
# B. Linux / CI 环境必跑（独立子 shell）

# 1) Linux / WSL（含真实 python3 与所需工具）；或由 CI ubuntu-latest 强制执行
sh generator/tests/cgi/subscription.test.sh
sh tests/test_core_rollback.sh
sh tests/test_core_alive.sh
sh tests/test_b1_fixes.sh
sh tests/test_p1e_c4_tls.sh        # P1-6 抓包需 P1E_NET=1；未开启时该子用例为信息项
sh tests/test_p1_doh_validate.sh   # Linux / OpenWrt 环境直接运行

# 2) P1-0 环境预检与 P1-0 DoH 校验（有 Docker 的本机或 Linux CI）
docker run --rm openwrt/rootfs:x86_64-24.10.8 \
  sh -c 'command -v jsonfilter && command -v wc && command -v awk && echo ENV_OK'
docker run --rm -v "$PWD":/w -w /w openwrt/rootfs:x86_64-24.10.8 \
  sh -c 'cd /w && sh tests/test_p1_doh_validate.sh'
)
```

B 类执行口径：上述脚本与 rootfs 容器命令全部由 `ci.yml` / `release.yml` 的 `test` job 在 `ubuntu-latest` 强制执行，**CI 未全过一律禁止发版**；本地仅在 Linux / WSL（含真实 `python3` 与所需工具）或有 Docker 的环境执行，原生 Windows Git Bash 不作本地必跑（实测 `subscription.test.sh` 与 `test_p1e_c4_tls.sh` 会因 WindowsApps `python3` 占位 stub 启动失败）。本地未执行时在记录中写「B 类 Linux 套件未在本地执行，以 CI test 通过为准」，**不得写成已通过，也不得用手工临时 `python3` shim 拼凑结果代替正式 CI**。

A 块末尾的 `[ -z "$(git status --porcelain)" ]` 要求工作区完全干净：应在 source release commit 提交后执行（对应 §1.7 时间点②/③）；若在提交前试跑，先按 §1.7 ①核对预期文件范围，正式记录以提交后的干净运行结果为准。A/B 两块均为独立子 shell，`set -euo pipefail` 与临时变量不会污染终端环境，也不会改变当前目录。

**发版提交内容核验（正式发版流程，source release commit 提交后、push 前执行）**

```sh
( set -euo pipefail

# source release commit 不得包含 dist/
test -z "$(git show --format= --name-only HEAD -- dist)"
# 基线脚本与其回归测试不得混入正式发版 commit
test -z "$(git diff --name-only origin/main..HEAD -- tools/check-release-baseline.py tests/test_release_baseline.py)"
)
```

基线脚本 `tools/check-release-baseline.py` 或其回归测试 `tests/test_release_baseline.py` 的改动，必须先作为独立普通修复合入 `main`，不得与正式发版 commit 混提；否则上面的核验非零退出，应拆分提交后再发版。原生 PowerShell 用对应的 `Test-Path` / 空值比较，或直接在 Git Bash 中执行该 `sh` 块（§1.3 已有约定）。

**勾选标准 — A 类（本地跨平台必跑，无 SKIP 例外）**

- [ ] `bun test` 通过（以实际输出为准）
- [ ] kit 冒烟通过（`KIT_NO_PUBLISH=1`；OUT 为 `mktemp -d` 下独立临时目录的 `mihomo-deploy`，`trap` 清理，不写死固定路径、不写仓库 `dist/`；tar.gz 与 zip 均生成）
- [ ] `node worker/test.mjs` 通过（worker 反代白名单）
- [ ] `tests/test_package.py --strict` 通过：完整全部项（以 `--strict` 退出码 0 且 0 SKIP 为准）、含两次构建字节完全一致；**SKIP 不算必跑通过**，不得写死或引用固定项数
- [ ] `tests/test_compat_env.sh` 通过（精简 BusyBox / 缺 applet 模拟回归）
- [ ] `tests/test_apply_revision.sh` 通过（revision 乐观锁与写锁回归）
- [ ] `tests/test_apply_net.sh` 通过（apply_net 并发回归）
- [ ] `tests/test_release_gates.py` 通过（release.yml 状态机 mock 回归；Windows 需 Git Bash 提供 `bash`）
- [ ] `tests/test_release_baseline.py` 通过（发布基线 snapshot / verify 离线 mock 回归，不访问真实 GitHub）
- [ ] `tools/check-shell.sh` 通过（含全部 shell 的 `sh -n`；如缺少 ShellCheck，按其脚本内降级为 `sh -n` 并在记录中注明，不算整组未执行）
- [ ] 四个前端文件 `node --check` 通过
- [ ] YAML 高亮、复制完整性、文档一致性、共享锁同步全部通过
- [ ] `check-test-env.sh` 与 `P1E_NET!=1` 的抓包子用例已阅读并记录（信息项），不影响 A 类必跑门禁；除这两项信息项外，A 类测试不得跳过或未执行
- [ ] `git diff --check` 无输出；`git status --short` 符合 §1.7 时间点口径，且 A 块末尾 `[ -z "$(git status --porcelain)" ]` 退出 0（提交 source release commit 后与本地门禁全部执行后必须完全干净，除 `/tmp` 基线文件外仓库零变更；脏工作区非零退出）
- [ ] `git diff --name-only -- dist` 为空，且本次 release commit 不含 `dist/`
- [ ] Windows 本地：先设 `$env:SUITE_DESKTOP=$env:TEMP`，使用 `py -3` 替代 `python3`；A 类可跨平台执行，B 类不作本地必跑

**勾选标准 — B 类（Linux / CI 环境必跑）**

- [ ] B 类脚本（`subscription.test.sh`、`core_rollback`、`core_alive`、`b1_fixes`、`p1e_c4_tls`、`test_p1_doh_validate.sh`）与 rootfs 两条 Docker 命令（P1-0 环境预检、P1-0 DoH 校验）全部由 `ci.yml` / `release.yml` 的 `test` job 在 `ubuntu-latest` 强制执行；**CI 未全过一律禁止发版**
- [ ] 本地仅在 Linux / WSL（含真实 `python3` 与所需工具）或有 Docker 的环境执行；原生 Windows Git Bash 不作本地必跑。本地未执行时记录「B 类 Linux 套件未在本地执行，以 CI test 通过为准」（rootfs Docker 也未执行时一并如实注明「本地未执行 rootfs Docker」）；**不得写成已通过，也不得用手工临时 `python3` shim 拼凑结果代替正式 CI**
- [ ] `release.yml` test job 自含 `ci.yml` test job 全部必跑脚本与 rootfs DoH（静态同步断言通过）；工作区洁净检查在最后；本地 A 类通过不代替 CI，CI 通过不代替 §5.4 真机验收

**勾选标准 — 发版提交内容核验（source release commit 提交后、push 前）**

- [ ] `git show --format= --name-only HEAD -- dist` 为空：source release commit 不含 `dist/`
- [ ] `git diff --name-only origin/main..HEAD -- tools/check-release-baseline.py tests/test_release_baseline.py` 为空：基线脚本与回归测试未混入正式发版 commit
- [ ] 基线脚本改动已先作为独立普通修复合入 `main`，未与正式发版 commit 混提

> 本地只跑校验，不执行发布链路的 `build.py kit` / `build.py dist` / `build.py release` 写仓库 `dist/`。kit 冒烟只写独立临时 OUT（`mktemp -d` 下的 `mihomo-deploy`），不写仓库 `dist/`；滚动 kit 规则见[第 7 节](#7-滚动-kit-例外)。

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
       - 若 `HAS_TAG=1`：prepare checkout 使用 `fetch-depth: 0`；解析 tag 指向的 commit（`git/ref/tags/$TAG` 的 `.object.type`/`.object.sha`，annotated tag 递归查 `git/tags/<sha>` 直到 commit）→ `git cat-file -e "$TAG_SHA^{commit}"` → `git merge-base --is-ancestor "$TAG_SHA" HEAD` → `git show "$TAG_SHA:generator/app/state.js"` 的 `APP_VERSION` 与 `openwrt/Makefile` 的 `PKG_VERSION` 必须行首精确等于 `v$VERSION` / `$VERSION` → `git diff --quiet "$TAG_SHA" HEAD -- install.sh` → 严格非 dist 源码树一致性检查 `git diff --quiet "$TAG_SHA" HEAD -- . ':!dist'`。返回 1（非 dist 源码有差异）拒绝 force 恢复，报错说明「tag 对应的非 dist 源码树与当前 HEAD 不一致，不可复现，禁止补发；请递增 patch 发新版本」；返回 >1（git 执行错误）同样报错退出。不要求 tag 必须等于尚未生成的 bot dist commit：正常 `dist: vX.Y.Z` 提交只改 `dist/`，非 dist/ 源码树一致即可保证 `install.sh`、openwrt 包与 generator 构建输入来自同一源码树；字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见 §7）。
       - 任一不符：输出 `::error::`（写明 tag 实际指向 SHA 与原因，并说明「已存在 tag 不可移动，禁止恢复并生成 Release，请递增 patch 发新版」）后 exit 1。全部通过才 `release=true`。
   - `force=false`：
     - 仅当 `DIST == v$VERSION` 且 `LOCKED` 为真 → `release=false`，跳过发布；
     - 否则只要 `DIST == v$VERSION` 或 `HAS_TAG=1` 或 `HAS_REL=1`（含 `LOCKED` 但 dist 未同步）→ 半发布或本地抢跑，直接失败：「半发布或本地抢跑，停下回报；补齐须用户同意后 workflow_dispatch force=true」；
     - 其余（全新未发布）→ `release=true`。
   - **`LOCKED` 但 `DIST` 不一致出口**（`HAS_TAG=1 && HAS_REL=1 && CORE_OK=1` 且 `DIST != v$VERSION`）：`force=false` 会落入「半发布或本地抢跑」失败分支，`force=true` 会先被「已完整发布，禁止 force」拒绝，**二者都在 `prepare` 失败**。这是「已发布制品与 main dist 指针不一致」：不得同版本恢复，也不得强推改写 dist/tag/Release；停下回报，排查 main 历史 / 外部改动原因，核查后递增新 patch 发布恢复一致（或经用户单独批准的非发布基础设施排查，但不得改写已发布制品）。
4. `test`：自含 `ci.yml` test job 的全部必跑项（生成器单测、kit 冒烟、worker、shell/前端语法、core rollback/alive、b1、P1E、apply_net、rootfs 预检与 DoH、发布状态机回归、基线对账回归、打包自检），另含 release 专属静态检查、sync-lock、test-env、兼容、revision 与工作区洁净；kit 冒烟使用独立临时父目录下 `mihomo-deploy` OUT 并以 `trap` 清理，不写死固定路径；`python3 tests/test_package.py --strict` 在 `ubuntu-latest`（有 node/sh）必须 0 SKIP，出现 `SKIP:` 即失败；CI→release 静态同步断言同时匹配 `tests/test_*.py`（含 `tests/test_release_baseline.py`）；工作区洁净检查必须在最后。
5. `build-ipk` / `build-apk`：并行产出当前版本 APK/IPK 并上传 artifact。
6. `published_check`（已发布检查）：
   - `tag` 不存在 → `skip=false`，继续发布。
   - `tag` 存在且 Release 存在、两个核心包附件齐全 → `skip=true`，后续 `publish` 不重复发。
   - `tag` 存在但 Release 缺失或核心包不全：这是半发布状态。`force != true` → 报错退出（未经用户同意 `force=true` 不得自动补齐）；`force == true` → 输出 `skip=false`，允许 `publish` 补缺。
   - 绝不提示或引导人工创建 Release/tag；`gh` 查询异常必须显式失败。
7. `publish`：仅当 `release=true` 且 `published_check.skip != true` 时执行；顺序见第 4 节（本地生成 kit → 本地 dist 闸门 → 上传 genkit → 同源闸门 → 提交 dist → 建 Release → 所有发布执行的制品一致性对账 → CF 对账 → CF↔genkit `--remote` 终验 → Telegram）。

- [ ] 确认 workflow 的 `prepare` 按 LOCKED / force 规则输出 `release=true`（新版本或用户同意的未锁定半发布）或 `release=false`（仅 dist 同步且已锁定才跳过）；已锁定或全新版本传 `force=true` 被拒绝
- [ ] 确认 `LOCKED` 但 `DIST` 不一致时 `force=false` 与 `force=true` 均在 `prepare` 失败（已发布制品与 main dist 指针不一致，不得同版本恢复或强推改写；停下排查 main 历史 / 外部改动后递增新 patch）
- [ ] 若 `force=true` 恢复已有 tag：`prepare` 已完成 HEAD == 远端 main、tag 解引用可读、祖先关系、tag 处版本、`install.sh` 与非 dist 源码树一致性（`git diff --quiet "$TAG_SHA" HEAD -- . ':!dist'`）校验；任一失败在准备阶段 exit 1，未创建任何 Release/产物
- [ ] 确认 `published_check` 对已锁定版本 `skip=true`，对半发布按 force 规则拒绝/允许补缺，且不引导人工创建 tag/Release
- [ ] 确认 `release.yml` test job 自含 `ci.yml` test job 全部必跑脚本与 rootfs DoH（静态同步断言通过）
- [ ] 记录 workflow run 链接；等待全部 job 完成
- [ ] **`force` 必须用户明确同意**；不得自行 dispatch 或跳过失败 job

---

## 4. 发布产物同步（publish 内部顺序）

`publish` 必须按以下顺序执行，任一步失败立即停止。job 级环境变量 `KIT_OUT: /tmp/mtun-kit-${{ github.run_id }}-${{ github.run_attempt }}/mihomo-deploy`：父目录按 run_id / run_attempt 唯一，子目录名 `mihomo-deploy` 满足 `make-router-kit` 的 `guardOut`。统一时序：**先本地同批构建（生成 kit → `build.py kit` / `dist` → 本地闸门），后上传 genkit 并核对同源，再提交 dist**；genkit 与 dist 是先后上线，不存在同步上线步骤。

1. checkout（`fetch-depth: 0`）、setup-bun、下载 ipk/apk artifacts。
2. **本地生成 kit（不发 genkit）**：working-directory 为 `generator`，env `KIT_NO_PUBLISH: '1'`；`rm -rf "$KIT_OUT"` → `bun scripts/make-router-kit.mjs "$KIT_OUT"` → 检查 `mihomo-deploy.tar.gz`、`mihomo-deploy.zip`、`generator.sh` 存在。此步骤不传 `KIT_PUBLISH`，不触碰线上 genkit / dist / Release；OUT 父目录按 run_id / run_attempt 唯一、子目录名 `mihomo-deploy` 满足 guardOut。
3. **写入本地 dist**：`python3 build.py kit "$KIT_OUT"` → `python3 build.py dist`（写入 APK/IPK、`install.sh`、`latest.txt`、`index.html`、`SHA256SUMS`）。
4. **本地提交前闸门（此时线上零改动）**：
   - **dist 自洽硬闸门**：`python3 tools/check-dist-consistency.py --version "v$VERSION"`：
     - `dist/latest.txt == vX.Y.Z`
     - `dist/index.html` 引用的本地文件与包文件都存在，当前版本 APK/IPK 存在且被引用
     - `SHA256SUMS` 全量校验（无缺、无多、无重复）
     - `dist/install.sh` 与根 `install.sh` 字节一致
     - `dist/generator.sh` 与 `generator/deploy/generator.sh` 一致
   - **源码 kit 同步闸门**：`python3 tools/check-kit-dist.py "$KIT_OUT" dist "v$VERSION"`（fresh kit 与 dist 文件逐字节一致、CGI 执行位、`APP_VERSION` 正确）。
   - 以上闸门必须在 genkit 上传之前完成。
5. **上传同一批 kit 字节到 genkit**：working-directory 为 `generator`，env `GH_TOKEN: ${{ secrets.GENKIT_TOKEN }}` 与 `KIT_PUBLISH_FROM_OUT: '1'`，执行 `bun scripts/make-router-kit.mjs "$KIT_OUT"`。`KIT_PUBLISH_FROM_OUT=1` 只读取 OUT 三件原文件（zip、tar.gz、`generator.sh` 原样 Buffer，`generator.sh` 已是 LF）调用 `publishKit`，不重打包、不清空 OUT、不写 dist；缺文件或与 `KIT_NO_PUBLISH=1` / `KIT_PUBLISH=1` 冲突时 exit 1 且不发网络请求；成功打印 URL 后 exit 0，上传异常非零。
6. **同源闸门（dist ↔ genkit）**：`sh tools/check-kit-sync.sh`（`GITHUB_TOKEN`），上传后核对本地 dist 与 genkit 官方 digest；失败即停，此时尚未提交 dist、尚未建 Release（进入 §6.1 窗口 B）。
7. **提交 dist 和 install.sh**：`git config user.name/user.email`、`git add dist install.sh`；无变化则不创建 bot commit，并跳过提交文件断言；有变化则 commit `dist: v$VERSION`，提交后断言 `git diff-tree --no-commit-id --name-only -r HEAD` 非空且每行都以 `dist/` 开头（含非 dist 文件则拒绝 push），再 push；输出当前 dist commit SHA 与是否新提交到 `GITHUB_ENV`。**先提交 dist 再建 Release**：反过来的话，Release 已建好而提交被拒（non-fast-forward / 临时网络）会让线上仍是旧包、后续运行又判「发过」直接跳过。
8. **建 GitHub Release**：workflow 该 `run` 块已开启 `set -euo pipefail`，手册展示的标准命令写法为 `( set -euo pipefail; python3 build.py release 2>&1 | tee /tmp/mtun-release.log )`。在该命令之前，用 `gh api` 记录运行前 tag 是否已存在及其 commit SHA 到 `GITHUB_ENV`（`TAG_WAS_PRESENT_BEFORE=0/1`、`TAG_COMMIT_SHA_BEFORE`；已存在时解引用 annotated tag 到 commit；查询 / 解引用非 404 失败即 exit 1）。随后 `python3 build.py release`：标题 `MTUN-XD vX.Y.Z`；tag 不存在时新建并指向刚提交的 dist commit（dist: commit 与 source release commit 的非 dist/ 源码树完全一致）；tag 已存在时不移动，按 6.2 核对并记录实际指向；Release 不存在时创建并上传全部核心包，已存在时只补缺失附件，不 PATCH 正文/名称、不 DELETE、不重传同名附件。单独引用或复制该管道时必须显式带 `pipefail`（与 `set -e` 同用），防止 `build.py release` 非零退出被 `tee` 的 0 退出码掩盖。
9. **制品一致性对账（所有发布无条件执行，不再有 `if: inputs.force == 'true'`）**：
   - 正文 SHA-256 比对（只核对、不改写正文）；附件列表与本地核心包一致；本地包 `sha256sum` 记录。
   - 调用 `python3 tools/check-release-baseline.py --repo "$GITHUB_REPOSITORY" verify-current --tag "$TAG" --expected-tag-sha "$EXPECTED_TAG_SHA" --packages-dir .`（`--repo` 是顶层全局参数，必须写在子命令前）。
   - `TAG_WAS_PRESENT_BEFORE=0` 时期望（expected）为当前 `git rev-parse HEAD`（bot dist commit）；`=1` 时为 `TAG_COMMIT_SHA_BEFORE`（证明 tag 未被移动）。
   - 核心包 digest 与「digest 为空则下载实算」统一由 `verify-current` 校验，不再在 shell 重复 digest / 下载逻辑（保留本地 sha 记录与附件列表核对）。
   - `verify-current` 同时校验 tag 存在 / 解引用、expected tag SHA、Release 存在且 `tag_name` 相符、draft 为 false、prerelease 与版本后缀匹配（正式版 false，不传 `--allow-prerelease`；按 §1 规则的 `-alpha.N` / `-beta.N` / `-rc.N` 预发布为 true，须显式带 `--allow-prerelease`，CI 按 `VERSION` 是否含 `-` 自动传 `PRE_ARGS`）、两核心包存在且 digest 一致；成功打印「✔ 当前发布制品校验通过（tag / Release / 核心包 digest）」并 exit 0，失败打印 `✘` 到 stderr 并 exit 1。
   - Job summary：正常发布标题为 `## 发布制品一致性对账`；force 使用 `## 人工授权恢复（force）对账`；记录 tag 实际 commit SHA、dist commit SHA、附件数、核心包 digest 校验通过、正文 sha 校验通过；**不得在正常发布写「人工强制重跑」**。
10. **CF 线上对账（无条件）**：`python3 tools/check-cf-release.py --version "v$VERSION" --timeout 300 --interval 10`，轮询至 `latest.txt`、`SHA256SUMS`、全部 SemVer 核心包摘要、`install.sh` 与 dist 一致；超时失败。
11. **CF ↔ genkit 线上同源终验（CF 通过后）**：`sh tools/check-kit-sync.sh --remote`（`GITHUB_TOKEN`），直接校验 CF/CDN 三件摘要与 genkit 官方 digest 完全一致；不一致失败且不发 Telegram（用户「工具升级」拿 CF 文件对 genkit 摘要）。
12. **Telegram 通知（最后，保持 `continue-on-error: true` 现状）**。

- [ ] **第 2–4 步本地生成 / 本地 dist 闸门失败：线上零改动**（主仓库 dist、CF、tag、Release、genkit 均未变）；保留日志，按 §6.1 窗口 A 处理
- [ ] 第 5 步 genkit 上传命令本身报错/超时/结果不明（可能已删旧件或部分上传），以及随后第 6 步 `check-kit-sync` 失败：一律进入 §6.1 窗口 B，禁止按窗口 A 处理，也禁止手工补 genkit / dist
- [ ] 同一批 kit 字节：第 2 步本地生成 → 第 4 步本地闸门 → 第 5 步 `KIT_PUBLISH_FROM_OUT=1` 原样上传，无重打包；genkit 与 dist 在同一受控批次内同源并逐项对账；不得只更新一边
- [ ] 只有 `dist: vX.Y.Z` 提交成功后才建 Release；失败时不得手工补 tag/Release；无变化时不创建 bot commit 并跳过提交文件断言
- [ ] 已有 Release 补齐只补缺失附件：不 PATCH 正文/名称、不 DELETE、不重传同名附件
- [ ] **所有发布**（正常与 force）都执行第 9 步制品一致性对账：正文 SHA、附件列表、核心包 digest 与 tag commit 指向均通过；正常发布不写「人工强制重跑」
- [ ] CF 对账失败：workflow 判失败且不发 Telegram；不手改 Release/tag/dist/SHA，不用 force，也不用 Re-run failed jobs 重跑整个 publish（见 6.3）
- [ ] CF 通过后 `sh tools/check-kit-sync.sh --remote` 终验通过；失败不发 Telegram
- [ ] Telegram 通知最后执行（`continue-on-error: true`）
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

### 5.2 GitHub Release / tag / 历史完整性与当前制品

**职责边界：** CI `publish` 第 9 步已对**所有发布**（正常与 force）执行制品一致性对账：正文 SHA-256、附件列表、核心包 digest（`verify-current`，digest 为空则带认证下载实算）、tag commit 指向、draft 为 false、prerelease 与版本后缀匹配（正式版 false；`-alpha.N` / `-beta.N` / `-rc.N` 预发布 true，CI 按 `VERSION` 是否含 `-` 自动传 `PRE_ARGS`）；第 10–11 步再执行 CF 线上对账与 CF↔genkit `--remote` 同源终验。本地 `tools/check-release-baseline.py verify` 只负责**历史完整性**（历史 tag、上一版 Release、main `latest.txt`、基线版本保留包），**不单独检查本次新 tag / Release**；完整验收必须同时看到 CI 制品一致性对账通过、CF 对账与 `--remote` 同源通过。

```sh
( set -euo pipefail

# BASE 在 §1.7 子 shell 内不会保留：这里重新赋值，值为 §1.7 输出并记录的基线目录
BASE=/tmp/mtun-release-baseline-<timestamp>          # §1.7 记录的基线目录
python3 tools/check-release-baseline.py verify --baseline "$BASE/release-baseline.json" --new-tag vX.Y.Z
)
```

`verify` 成功打印「✔ 历史 tag、上一版 Release 与保留 dist 包对账通过」并 exit 0；不一致 / API / 网络 / git 错误打印 `✘` 到 stderr 并 exit 1（argparse 缺参为 2）。**基线 JSON 绑定脚本身份（`tool_sha256`）**：`snapshot` 记录生成时脚本自身的 SHA-256，`verify` 在读取任何远端数据前先核对当前脚本与基线记录是否一致；缺字段或不一致会拒绝，说明脚本在快照与对账之间被改动 / 无法确认身份，**需用当前脚本重新 `snapshot`** 后再对账。脚本自动核对四类：

1. 历史 tag 零变动：精确剔除本次新 tag 的 `refs/tags/<new>` 与 `refs/tags/<new>^{}` 后与基线严格相等（新 tag 存在或不存在均可）；
2. 上一版 Release 六字段零变动：`tag_name` / `published_at` / `draft` / `prerelease` / `body_sha256` / `assets`；
3. 当前 main 的 `dist/latest.txt` == `--new-tag`；
4. 基线版本（基线 `latest.txt` 去掉前导 `v`）的保留包在当前 main `SHA256SUMS` 中仍在且哈希不变。

未版本化 kit 文件名不含 `base_ver`，不参与旧包保留比对；更早的回滚版本允许被轮换移除（旧版本筛选只对文件名包含 `base_ver` 的条目）。取消手写 `diff -u` 对比基线；历史 tag / 旧 Release 的变动不再靠人工逐项比对。

当前新 Release 的完整性以 CI 第 9 步 `verify-current` 为准（tag 解引用与 expected SHA、Release 存在且 `tag_name` 相符、draft 为 false、prerelease 与版本后缀匹配（正式版 false；预发布 true，校验时须带 `--allow-prerelease`）、两核心包存在且 digest 一致，另由 shell 核对正文 SHA 与附件列表）。本地可如下只读复核（需本地根目录存在当前版本两核心包）；`--repo` 是顶层全局参数，非默认仓库时必须写在子命令前；`--expected-tag-sha` 可省略，或填实际 tag commit——正常新发为 bot dist commit，恢复为运行前记录的 tag commit SHA：

```sh
( set -euo pipefail

python3 tools/check-release-baseline.py verify-current --tag vX.Y.Z --packages-dir .
# 或同时锁定期望 tag commit：
# python3 tools/check-release-baseline.py verify-current --tag vX.Y.Z --expected-tag-sha <commit_sha> --packages-dir .
)
```

`verify-current` 成功打印「✔ 当前发布制品校验通过（tag / Release / 核心包 digest）」并 exit 0；失败打印 `✘` 到 stderr 并 exit 1（argparse 缺参为 2）。校验口径：**draft 必须为 false；prerelease 必须与版本后缀匹配——正式版为 false（不带 `--allow-prerelease`），按 §1 规则的 `-alpha.N` / `-beta.N` / `-rc.N` 预发布为 true（此时校验必须显式带 `--allow-prerelease`；CI 按 `VERSION` 是否含 `-` 自动传 `PRE_ARGS`）**。本地手动复核预发布版本时，请在命令末尾加 `--allow-prerelease`；正式版不加。

- [ ] CI 制品一致性对账通过（正文 SHA、附件列表、核心包 digest 与 tag commit 指向；draft 为 false，prerelease 与版本匹配：正式版 false，`-alpha.N` / `-beta.N` / `-rc.N` 预发布 true 且 CI 自动传 `PRE_ARGS`）—— 所有发布均执行
- [ ] Release 标题为 `MTUN-XD vX.Y.Z`、tag 为 `vX.Y.Z`；draft 为 false，prerelease 与版本匹配（正式版 false；带 `-alpha.N` / `-beta.N` / `-rc.N` 的预发布按规则标 pre-release，为 true）
- [ ] 正常新发 tag 由 GitHub 指向本次 bot dist commit（`dist:` commit 与 source release commit 的非 `dist/` 源码树完全一致）；恢复时若 tag 已存在则不移动，记录其完整 commit SHA 并确认已通过 prepare 的非 dist 源码树一致性校验
- [ ] 核心 APK/IPK 附件齐全，Release asset digest 与本地核心包实算 / `dist/SHA256SUMS` 一致（由 `verify-current` 自动校验确认）；`-r1` 固件包如由后续 workflow 生成，不得替换基础包
- [ ] Release 正文由 `release_body()` 生成，含当前 CHANGELOG；无 U+FFFD；小节标题与安装包表无 emoji
- [ ] `check-release-baseline.py verify` 四类自动核对通过（历史 tag 零变动 / 上一版 Release 六字段零变动 / main `latest.txt` / 基线版本保留包），且 `tool_sha256` 身份校验通过（脚本变更后已用当前脚本重新 `snapshot`）；无需手写 `diff -u`
- [ ] CF 对账与 CF↔genkit `--remote` 同源终验通过（见 §5.3）；本地 `verify` 只是历史完整性，不替代以上 CI 对账
- [ ] 若为 `force` 补齐且恢复前 tag 已存在：记录 tag 实际指向的完整 commit SHA，确认已通过 `prepare` 非 dist 源码树一致性校验；非预期立即停止并改走新 patch
- [ ] 记录 Release URL 与 tag 目标提交（完整 commit SHA）
- [ ] 不删除已发布 tag、Release 或附件；历史版本保持可下载
- [ ] 如需清理 Actions 运行记录：只清理当前与上一正式版本之前的已完成运行，保留进行中的运行与近两版发布记录
- [ ] 清理记录不得替代 tag/Release/dist/CF 对账

### 5.3 CF 线上与同源核对

```sh
python3 tools/check-cf-release.py --version vX.Y.Z --timeout 300 --interval 10
sh tools/check-kit-sync.sh                 # dist ↔ genkit（本地文件）
sh tools/check-kit-sync.sh --remote        # CF/CDN ↔ genkit 线上同源终验（GITHUB_TOKEN；CF 通过后）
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
- [ ] CF 通过后 `sh tools/check-kit-sync.sh --remote`（`GITHUB_TOKEN`）终验通过：CF/CDN 三件摘要与 genkit 官方 digest 完全一致；不一致不发 Telegram 并按第 6 节处理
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
- [ ] 升级路径与差异项结果记入第 8 节；真机未验证项逐项列出（无则「无」，不得留空）

---

## 6. 失败处理

### 6.1 失败窗口 A / B（按 genkit 上传操作是否已开始区分）

**窗口记录口径**：窗口 A / B 只标记**原始物理失败位置**（genkit 上传操作是否已开始）；窗口 B 经基线核对后采用窗口 A 的**恢复入口**时，发布记录中的失败窗口仍填 **B**，并在备注写明「原始失败窗口 B；经 pre-upload-state.json 与失败后只读复测比对线上未变化，采用窗口 A 恢复入口」，不得把原始窗口改写为 A。

**窗口 A（进入 genkit 上传步骤之前失败）**：`test`、`build-ipk` / `build-apk`、本地 kit 生成、本地 `build.py kit` / `build.py dist`、`check-dist-consistency`、`check-kit-dist` 等任何本地步骤或闸门失败；此时尚未执行第 5 步「上传同一批 kit 字节到 genkit」命令。

- 主仓库 `dist`、CF、tag、Release、genkit **均无线上改动**。
- 保留失败 job 日志与 run 链接；同一版本正常触发（`force=false`）即可，不需要 `force`。若修复代码/环境后产生了新提交，用 `git push origin main` 触发（`force=false`）；若源码无需修改、目标 commit 已在远端 main（例如纯 runner 网络/环境抖动失败），必须用 `workflow_dispatch`（Actions → Release → Run workflow，选 `main`）并显式传 `force=false` 触发——**不要靠重复执行 `git push` 重跑**，源码未变时它会得到 `Everything up-to-date` 而不产生新的 `push` 事件。
- 不手工补 tag、Release、附件或 dist；不直接改 `dist/latest.txt` / `SHA256SUMS`。

**窗口 B（自 genkit 上传操作开始起计算）**：`publishKit` 先删除 genkit 上同名旧附件、再逐个上传新附件。因此第 5 步上传命令本身失败、超时、部分上传成功或结果无法确认，以及上传后的 `check-kit-sync` / 提交 dist / 建 Release / 制品一致性对账 / CF 对账 / `--remote` 终验任何一步失败，**一律进入窗口 B**；不得仅凭上传命令非零退出就当作窗口 A。只有同时满足以下两点，才可按**窗口 A 的恢复入口**处理，否则一律按窗口 B 保守处理（核对不了也按窗口 B）：

**①** 经只读核对确认线上 genkit 三件附件的内容 digest 与发布前基线一致（文件字节未被换掉；这只证明文件内容一致，不等于上传期间未发生删除/重传等元数据操作，因此必须同时满足第②点）；

**②** 主仓库 `origin/main`（commit SHA 及 `dist/latest.txt` / `dist/SHA256SUMS` 摘要）、CF 线上 `latest.txt` 与 `SHA256SUMS` 摘要、目标 tag（是否存在及 commit SHA）、目标 Release（`tag_name` / `name` / `draft` / `prerelease` / `published_at` / `body_sha256` / 各附件 digest+size+state，或确认不存在）均与发布前基线完全一致、未发生变化。

**上述对比所需的发布前摘要与状态，必须在开始发布前（最晚在 genkit 上传操作开始前）按 §1.7「发布前线上状态精确基线」块采集。仅当生成的 JSON 中 `complete == true` 且主仓库 dist / CF 字段齐全时，才具备核对基础；任一对象缺少可对比的发布前摘要或状态记录，均不得适用窗口 A 恢复例外，一律按窗口 B 保守处理。** 其中 `main_dist.commit_sha` 必须是采集时执行 `git fetch origin main` 后的真实 `origin/main` SHA，不得用本地 `HEAD` 或未 fetch 的旧缓存代替；窗口 B 即使按上述核对采用窗口 A 的恢复入口，**原始物理失败窗口在发布记录中仍记为 B，不得改记为 A**。（窗口 B 按窗口 A 处理前，还应把上面 JSON 与失败后的只读复测逐项比对一致。）

- 前段可能 genkit 已部分或全部换新而 main `dist` 与 CF 仍旧（工具升级摘要对账可能报错）；后段可能 `dist` 已换但 Release / CF / 制品一致性对账 / `--remote` 未齐。
- 立即停止回报：记录 run ID、批次标识、各线上对象当前状态与摘要（genkit 三件附件、main `dist/latest.txt`、CF 线上、tag / Release / 核心包；如 `check-kit-sync.sh` 输出）。
- **严禁手工上传 genkit、手改 dist、手工建 Release、改 tag，或在 GitHub 页面「Re-run failed jobs」碰运气。**
- 恢复入口按下表判定；恢复必须完成同批 genkit / dist 核对、Release 制品一致性对账、CF 对账和 `--remote` 终验才算完成。

**恢复入口判定表**（记 `LOCKED = (HAS_TAG=1 && HAS_REL=1 && CORE_OK=1)`；`DIST` 为当前 main `dist/latest.txt`；`HAS_TAG` / `HAS_REL` / `CORE_OK` 取自 `prepare` 查询结果。条件与 `prepare` / `published_check` 代码逐条一致）：**本判定表仅适用于正式 SemVer 发版；滚动 kit 不套用本表，其失败处置与恢复边界见第 7 节。**

| # | 当前状态（条件） | 允许的恢复入口 | 代码依据与禁止项 |
| --- | --- | --- | --- |
| ① | 仅 genkit 已变或状态不明；`DIST != v$VERSION` 且 `HAS_TAG=0` 且 `HAS_REL=0`（主仓库 dist/tag/Release 均未进入本版） | **用户确认后重新走正常流程 `force=false`**：<br>• 修复源码/环境后产生新提交 → `git push origin main` 触发；<br>• 源码无需修改、现有 commit 已在 main → 用 `workflow_dispatch` 且 `force=false` 触发（重复 `git push` 无新 commit 不会触发 workflow）。<br>两种情况均禁止 `force=true`。 | `prepare`：`force=false` 不满足 `DIST == v$VERSION && LOCKED`、也不命中任一已进入条件，落入全新分支输出 `release=true`；`force=true` 会命中 `DIST != v$VERSION` 且 `HAS_TAG=0` 且 `HAS_REL=0` 的「尚未进入发布流程」检查直接 exit 1，**严禁 force=true**。`published_check` 因 `HAS_TAG=0` 输出 `skip=false`。 |
| ② | 已进入半发布但未 `LOCKED`：不满足①的全新条件（`DIST == v$VERSION` 或 `HAS_TAG=1` 或 `HAS_REL=1` 任一成立），且非 `HAS_TAG=1 && HAS_REL=1 && CORE_OK=1` | 经用户明确同意后 `workflow_dispatch` 传 **`force=true`** | `prepare` 在 `force=true` 下不命中 LOCKED / 全新拒绝，但仍须通过 `HEAD == 远端 main tip`；`HAS_TAG=1` 时还必须通过 tag 解引用/可读/祖先/版本/`install.sh`/非 dist 源码树一致性校验，否则 exit 1。`published_check`：`HAS_TAG=0` 直接 `skip=false`；`HAS_TAG=1` 的半发布在 `FORCE=true` 下输出 `skip=false`。 |
| ③ | 已 `LOCKED` 且 `DIST == v$VERSION`（tag、Release、两个核心包齐全，main dist 指针也已同步）；仅 CF 对账或 `--remote` 终验未过 | **只读复查**：`python3 tools/check-cf-release.py --version vX.Y.Z --timeout 300 --interval 10` 与 `sh tools/check-kit-sync.sh --remote` | `prepare`：`force=false` 因 `DIST == v$VERSION && LOCKED` 跳过发布；`force=true` 被 LOCKED 拒绝。不用 force、不重跑整个 publish、不发新 Release、不改 tag/dist；排查 CF 缓存/回源或 genkit 状态；若最终确认制品本身有缺陷则递增新 patch（§6.3）。 |
| ④ | `LOCKED` 但 `DIST != v$VERSION`（已发布制品与 main dist 指针不一致） | 无同版本恢复入口；停下排查 main 历史/外部改动后递增新 patch（或经用户单独批准的非发布基础设施排查，不得改写已发布制品） | `prepare`：`force=false` 因 `DIST != v$VERSION` 且 `HAS_TAG` / `HAS_REL` 成立落入半发布失败；`force=true` 先被 LOCKED 拒绝；二者都 exit 1。不得同版本恢复或改写 dist/tag/Release。 |

> 注：若已 `LOCKED` 且 `DIST == v$VERSION`，但失败发生在第 9 步制品一致性对账（正文 SHA、附件列表、核心包 digest 或 tag 指向不符），不适用③的 CF/`--remote` 只读复查：已发布制品已齐，不得 `force`、改写或重发；停下核对现场后按 §6.3 以新 patch 修复。

### 6.2 半发布状态（dist 已提交但 Release/tag 未完成，或 tag/Release 已建但核心包不全）

- 停下回报；不得手工建 tag/Release、不得传附件、不得强推覆盖。
- **只有用户明确同意**后，才能用 Actions → Release → Run workflow 传 `force=true` 补齐同一版本；CI 只补缺失项，不覆盖：不移动已存在 tag、不改 Release 正文、不删改已有同名附件。
- `force` 重跑同样必须完成正文 SHA、附件列表、核心包 digest（第 9 步 `verify-current`）、CF 对账与 `--remote` 终验；不得跳过。
- 边界：若恢复前 tag 已存在，tag 不会移动；验收时必须记录 tag 实际指向的完整 commit SHA。若指向非预期提交，停止回报，改走新 patch。
- 已有 tag 的恢复在 `prepare` 阶段即强制校验 HEAD == 远端 main、tag 解引用可读、tag commit 是 HEAD 祖先、tag 处 `APP_VERSION`/`PKG_VERSION` 正确、`install.sh` 与 HEAD 一致，以及严格非 dist 源码树一致性 `git diff --quiet "$TAG_SHA" HEAD -- . ':!dist'`（返回 1 或 >1 均失败）；不合格在创建任何 Release/产物前直接失败并报出实际 tag SHA，不再只依赖事后人工发现。不要求 tag 等于尚未生成的 bot dist commit：正常 `dist: vX.Y.Z` 只改 `dist/`，非 dist/ 源码树一致即可保证 `install.sh`、openwrt 包与 generator 构建输入来自同一源码树；字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见 §7）。

### 6.3 已完整发布版本及 CF 对账失败

- 已完整发布（`LOCKED` = tag + Release + 两个核心包齐全）的 tag、Release、dist 与附件永不改写；发现问题只能递增 patch 发新版，`prepare` 对已完整发布版本直接拒绝 `force=true`。
- **`LOCKED` 但 `DIST` 不一致出口**（`HAS_TAG=1 && HAS_REL=1 && CORE_OK=1` 且 `DIST != v$VERSION`）：`force=false` 与 `force=true` 都在 `prepare` 失败。这是「已发布制品与 main dist 指针不一致」：不得同版本恢复，也不得强推改写 dist/tag/Release；停下回报，排查 main 历史 / 外部改动原因，核查后递增新 patch 发布恢复一致（或经用户单独批准的非发布基础设施排查，但不得改写已发布制品）。
- CF 对账失败（含 CF 通过后的 `--remote` 终验失败）但 Release / tag / 核心包已齐：workflow 失败、不发 Telegram；不得手改 Release/tag/dist/SHA，也不用 `force` 重发，**禁止在 GitHub 页面用「Re-run failed jobs」重跑整个 `publish`**（会重走提交 dist 与发布步骤）；改用只读命令 `python3 tools/check-cf-release.py --version vX.Y.Z --timeout 300 --interval 10` 复查并排查 CF 缓存 / 回源，`--remote` 可单独用 `sh tools/check-kit-sync.sh --remote` 复查。制品本身有错则发新 patch。

### 6.4 通用规则

- 不手工跳过失败的 Actions，不伪造对账，不在 dist 与 Release 不一致时宣称发布完成。
- `force=true` 必须用户明确同意，且只允许未锁定的半发布状态；已完整发布或全新未进入发布流程时由 `prepare` 直接拒绝。
- 所有发布都执行第 9 步制品一致性对账；`force` 只补缺、不覆盖已有附件，Job summary 标题为 `## 人工授权恢复（force）对账`；正常发布标题为 `## 发布制品一致性对账`，**不得在正常发布写「人工强制重跑」**。正文 SHA（只核对、不改写）、附件列表、核心包 digest、CF 对账与 `--remote` 终验均不得跳过。
- `release.yml` 已有 `concurrency.group: release-main` 且 `cancel-in-progress: false`，同一时刻只跑一个发布流程；运行中的 Release workflow 禁止手动 Cancel（GitHub 页面或 `gh run cancel`），确需中止必须先获用户明确同意并记录当前状态。
- GitHub 同一 `concurrency.group` 最多同时存在 1 个运行中任务与 1 个排队任务；新 push 可能替换尚未开始运行的排队任务（不会替换正在运行的任务，`cancel-in-progress: false`）；禁止上一个正式发版未完成前推送下一个 source release commit 或连续堆积发版提交；若排队任务被替换，必须核对最终实际执行的 commit SHA 并在发布记录中写明。
- 任何失败都记录：失败 job/step、run 链接、日志片段（脱敏）、当前线上状态。

---

## 7. 滚动 kit 例外

**滚动配置工具包（kit）不属于正式发版。**

- 滚动 kit 发布在独立仓库 `OpenWrt-MTUN-XD/genkit`（tag `genkit`）；主仓库 GitHub Release 只放正式版本。
- 滚动 kit 不更新 `APP_VERSION` / `PKG_VERSION`，也不产生新的主仓库 tag/Release。
- **本地 `make-router-kit` / `build.py kit` 只允许写入临时 OUT 目录做验证**（例如 `$(mktemp -d)/mihomo-deploy`）；**禁止**把 `build.py kit` 指向仓库 `dist/` 后提交半更新的 `dist/index.html`、`dist/SHA256SUMS` 或 kit 文件。
- **禁止手工把 kit 文件复制进 `dist/`**，也禁止单独提交 `dist/index.html` 或 `SHA256SUMS` 的部分更新。
- **滚动更新 genkit + dist 必须单独获得用户明确授权**：同一受控批次（记录批次标识，主仓库可用 workflow run ID 或自定义批次号）内先后完成 genkit 与 dist 全量更新并逐项对账；跨仓库不具备技术上的绝对原子事务，任一侧失败或未完成对账均不得宣布完成，必须保留批次标识、已完成步骤与恢复记录。该批次还须完成 `check-kit-dist`、`check-kit-sync`（含 `--remote`）、`dist` 自洽与 CF 对账；不得只更新其中一边后即宣称完成。
- **不套用正式发版状态机**：滚动 kit 同样遵守 §6.1 窗口 B 的停止执行、禁止手工补件、批次记录与同源验收原则，但**不套用正式发版的 `LOCKED` / `force` 恢复状态机（§6.1 恢复判定表）**——滚动 kit 不改 `APP_VERSION` / `PKG_VERSION`、不产生主仓库 tag/Release，且当前正式版本通常已 `LOCKED`，不能按表③「只读复查」搁置，也不能靠 `force=true` 重发。
- **滚动 kit 独立自动发布与恢复的自动化入口当前尚未实现**：仓库 `.github/workflows/` 仅有 `ci.yml`、`docs-pages.yml`、`firmware-release.yml`、`firmware.yml`、`release.yml`，没有滚动 kit 专用 workflow；`make-router-kit.mjs`（`KIT_PUBLISH=1`）只负责上传 genkit，`build.py kit` 只复制三件产物到本地 `dist/` 并重算 index / SHA256SUMS（不写 genkit、不推远端），两者都不是同批闭环入口。因此发生滚动 kit 半完成（genkit 与 `dist` / CF 不一致或状态不明）时，立即停止并保留批次标识、genkit 摘要状态与失败现场报告用户；**恢复入口未实现前不得临时手工执行上传 genkit、手改 `dist/` 或单独提交部分 `dist/` 文件来拼凑恢复**。
- **唯一受控恢复路径**：回到**正式 CI 发版链路**由机器同批完成「本地生成 kit → 本地 dist 闸门 → 原样上传 genkit → dist↔genkit 核对 → 提交 dist → 制品对账 → CF 对账 → `--remote` 终验」。若当前正式版本尚未 `LOCKED` 且满足 §6.1 的正式恢复条件，按 §6.1 表对应入口恢复；若当前正式版本已 `LOCKED`（纯滚动 kit 场景常态），则须经用户同意后**递增新 patch 正式发版**完成同源恢复，不得改写已发布版本。**因滚动 kit 恢复而递增的新 patch，CHANGELOG 必须记录用户实际可感知的变更；若本次仅为恢复发布链路 / 重建同源发布产物而无功能改动，按项目既定维护性变更口径如实填写构建/发布链路或依赖同步维护说明，严禁虚构未做的功能新增或修复。**
- 正式发版由 CI 按第 4 节先本地同批构建 kit 与 dist、通过本地闸门，再把同一批 kit 字节上传 genkit 核对后提交 dist，最后建 Release 并对账；`tag` 固定正式版本的源码输入（非 dist 源码树）；字节级产物以当次 CI 构建结果及其 SHA-256 为准（构建环境 zlib / SDK 等差异见本节说明）。滚动 kit 仍不随旧 tag 冻结：`dist/` 里的 kit 随发布更新。
- 构建环境（zlib / SDK 等）差异可能导致本地与 CI 的字节级产物不同；正式发布的字节级产物以当次 CI 构建结果及其 SHA-256 为准，跨环境比对以 CI 产物为准。
- kit 内文本只允许 LF；内容指纹与版本戳必须稳定。

---

## 8. 发布记录模板

每次发布复制填写并附在发布记录/回复中。**不可变规则：已发布的 tag / Release 不得回退或改写；只能前向修复发新 patch，或按 §6.1 恢复入口判定表（及 §6.2 状态机）恢复。** **`force` 授权需留痕：授权时间 / 原话摘要、恢复前 tag 完整 SHA、`prepare` 非 dist 源码树校验结果，逐项写入下表。** 「发布前线上状态」直接记录可核对的值或完整附上 §1.7 `pre-upload-state.json` 内容，不能只留重启即失效的 `/tmp` 路径；现有 `snapshot` 已覆盖历史 tags / 上一版 Release 等历史基线，本项专门补齐滚动 genkit、CF 线上与本次目标 tag / Release 的精确摘要。失败后停在哪一步与线上变化记入「备注」或相应字段。

| 项目 | 记录 |
| --- | --- |
| 版本号（SemVer） | `vX.Y.Z` |
| 实际测试 commit 与本地必跑 | source release commit SHA；测试后复验 HEAD；A 类本地必跑实际结果；`test_package.py --strict` 实际通过项数 / SKIP 数（必须为 0）；基线 JSON 路径（`/tmp/.../release-baseline.json`）；B 类本地执行情况：未执行写「B 类 Linux 套件未在本地执行，以 CI test 通过为准」，rootfs Docker 未执行时一并如实注明「本地未执行 rootfs Docker」，不得写成已通过；发版提交内容核验已通过（HEAD 无 `dist/`；基线脚本 / 测试未混入） |
| 源 release commit | `chore(release): vX.Y.Z` 的 commit SHA |
| 最终 dist commit | `dist: vX.Y.Z` 的 commit SHA |
| 发布批次标识 | 同批批次号或 workflow run ID（关联 genkit / dist 与审计） |
| 发布前线上状态 | 直接填写可核对的摘要值，或完整附上 §1.7 `pre-upload-state.json` 内容（含 JSON 代码块）；不得只留重启即失效的 `/tmp` 路径。必须含：genkit `generator.sh` / `mihomo-deploy.tar.gz` / `mihomo-deploy.zip` 各自 SHA-256；CF `latest.txt` 与 `SHA256SUMS` 的 SHA-256；main `origin/main` 的 commit SHA 及 `dist/latest.txt` 与 `dist/SHA256SUMS` 的 SHA-256；`complete` 值；本次目标 tag 状态（是否存在及 commit SHA）；本次目标 Release 状态（是否存在、`tag_name` / `name` 标题 / `draft` / `prerelease` / `published_at` / `body_sha256`（与 §5.2 normalize_release 同一口径）/ 各附件 `digest`、`size`、`state`）。逐项填写，不得留空。 |
| tag / Release | `vX.Y.Z` / `MTUN-XD vX.Y.Z` URL |
| Workflow run | run 链接 + 结论（success/failure） |
| 原始失败窗口 | 仅失败/半发布时填写：A 或 B（按 genkit 上传操作是否已开始的物理位置，不因改用窗口 A 恢复入口而改写）；未失败填「无」 |
| 自动化门禁 | bun / package / compat / apply / shell / docs / sync-lock 结果；CI 制品一致性对账（正文 SHA / 附件列表 / 核心包 digest / tag commit 指向）结果 |
| dist 自洽闸门 | `check-dist-consistency` 结果；index / SHA256SUMS 核对结果 |
| kit / genkit 闸门 | `check-kit-dist`、`check-kit-sync` 结果 |
| 核心包与 digest | APK / IPK 文件名、大小、SHA-256（与 Release digest 一致，由自动对账校验确认） |
| CF 对账 | latest / SHA256SUMS / 核心包 / install.sh / kit；首次一致时间；CF↔genkit `--remote` 终验结果 |
| 历史未变（verify 四类自动核对） | 历史 tag 零变动 / 上一版 Release 六字段零变动 / main `latest.txt == vX.Y.Z` / 基线版本保留包仍在且哈希不变；脚本输出与退出码 |
| force 授权与恢复前 tag SHA | 非 force 填「无（force=false）」；force 填授权时间 / 原话摘要、恢复前 tag 完整 SHA（无 tag 填「不存在」）、`prepare` 非 dist 树校验结果 |
| 真机验收（如适用） | 设备、升级前后版本、`doctor`、`config.yaml` 哈希、页面/端口结果 |
| 真机未验证项 | 逐项列出未测范围（无则「无」，不得留空） |
| 结论 | `发布成功` / `CI 门禁失败，未发布` / `半发布，待授权恢复` / `Release 已发布，CF 对账未完成` / `制品缺陷，修复后发新 patch` / `真机验收未完成` |
| 备注 | 失败与异常说明（脱敏） |

---

**执行口径：** 每次正式发版至少完成第 0–6、8 节；第 7 节仅在确需滚动 kit 时适用（且必须先获得单独授权）；第 5.4 节按本次改动范围触发，涉及**安装、升级、卸载、包脚本、LuCI 页面、配置工具/配置生成、80 端口路由或运行时行为**时必做；未验证项如实注明，不把未执行写成通过。
