# 变更记录

## 未发布（等待发版批准）

### 状态条上移

- 将底部状态栏（等待配置 / 配置已生成摘要 / 行数 / 版本号）移到页面顶部、步骤导航上方；改为顶部 sticky，三步都可见

### 参数设置间距

- 取消「进阶参数」的 `margin-top: auto` 压底布局；基础设置与进阶参数恢复正常 15px 间距，不再留下大段空白

### 节点导入 / 参数设置滚动

- 视口高度统一固定：状态条与三步导航常驻，节点导入和参数设置各自区域内滚动（细滚动条、右侧预留槽位），不再整页滚动遮挡内容
- 状态条按当前步骤的实际滚动条槽宽右缩（`--step-gutter`），与下方卡片左右边界对齐；预览步骤槽宽为 0 时保持满宽

## 2027.01.20

### 配置预览滚动

- 进入预览步骤时锁定页面高度，长配置的纵向滚动条留在预览框内；按钮行保持可见，查看任意位置配置都能直接点「载入配置文件」

### 写盘超时边界

- `api_try` 候选地址探测增加 `--connect-timeout 3`：被防火墙丢包的地址不再每个白等 20 秒，总超时仍为 20 秒
- 「载入配置文件」「恢复备份配置」写盘超时由 60 秒提高到 90 秒；超时与连接中断提示改为“写盘可能仍在执行/结果未知，请刷新页面确认”

## 2027.01.19

### 恢复后表单保护

- 「恢复备份配置」成功后，改为绿色成功提示，明确说明备份已生效、内核已重载、旧表单已锁定；刷新会清空表单的说明放到被拦截提示和文档中
- 恢复成功后页面表单标记为过期，再点「载入配置文件」只提示不写盘（避免旧表单带新 revision 通过校验、覆盖刚恢复的配置）；「备份当前配置」「恢复备份配置」仍可用

## 2027.01.18

### 主按钮层级

- 配置预览区将「载入配置文件」设为主按钮（蓝色）；「下载配置文件」降为普通按钮，备份/恢复保持次要按钮

### 状态栏摘要

- 底部「配置已生成 · 节点 X 个 · 方案 · 配置项 X 条」改为居中加粗；左右两侧预留等宽网格，节点数与配置项摘要更醒目，行数/大小仍靠右

## 2027.01.17

### 配置备份与恢复

- 配置工具新增「备份当前配置」：通过 `GET ?dump=1`（Bearer secret）下载当前生效的 `config.yaml`；只读、禁止缓存、无配置返回 404
- 新增「恢复备份配置」：选择本地 YAML 文件，确认后复用现有 `writeFile` 链路（revision 乐观锁 + `mihomo -t` + 回滚）写盘并重载；不新增第二写盘路径，409/423 处理复用
- 新增 `tests/test_apply_dump.sh`（5 项）与 `generator/tests/unit/apply-backup.test.mjs`（4 项），打包自检静态断言同步扩展

## 2027.01.16

### 配置写盘乐观锁

- `mihomo-apply` 新增 GET `?rev=1`（Bearer 鉴权）读取当前 `config.yaml` 的 revision（加盐哈希）；POST 通过 `?rev=<revision>` 带上页面打开时的版本
- revision 不一致返回 `409 Conflict`，写入前会二次核对，避免两个标签页或面板/CLI 修改后旧页面静默覆盖
- 新增 `/tmp/mtun-xd-apply.lock` 写锁：并发写返回 `423 Locked`；陈旧锁按 PID + cmdline 归属接管（防崩溃残留撞上复用 PID 导致永久 423）；卸载时清理，`doctor` 残留检查纳入该锁
- 配置工具启动时读取 revision，载入成功后用回包 `rev=<新版本>` 更新；409/423 给出明确提示；旧 CGI 不支持 revision 时不显示写盘按钮
- 新增 `tests/test_apply_revision.sh`（服务端回归：有 `/proc` 的环境 17 项，含 PID 复用接管）与 `apply-revision.test.mjs`（4 项，客户端单测）；打包自检总数 246
- uhttpd 不传自定义请求头，revision 因此走 query/响应 body，不走 `X-Mtun-Revision` header

## 2027.01.15

### 清理安装残留

- `install.sh` 安装成功后自动删除下载到 `/tmp` 的入口脚本（`/tmp/mtun-xd-install.sh`）；失败时保留，方便原样重试
- 后台安装：父进程退出时删除入口脚本，子进程成功后删除 `/tmp/mtun-xd.install.sh`；只处理这两个已知路径，不碰其它文件
- 兼容模拟回归新增自删/不误删断言；`mtun-xd doctor` 正常安装后不再提示安装脚本残留
- 文档补充后台模式口径：入口脚本在父进程退出时即删除，实际安装脚本副本为 `/tmp/mtun-xd.install.sh`，失败时保留

### 诊断输出

- `mtun-xd doctor` 默认改为简洁摘要：全部正常时显示 `全部检查通过（12/12）`、版本行、分类汇总和残留检查；存在异常时正常项折叠计数，警告/错误逐项展开（GEO 拆成 `GeoSite.dat` / `geoip.metadb` 两项检查）
- 新增 `mtun-xd doctor --verbose`（`-v`）：保留完整逐项检查清单，检查项和退出码语义不变

## 2027.01.14

### 兼容性加固

- `unzip` 选择改为实测 applet：有链接但 `unzip -h` 报 `applet not found` 时，`mtun-xd` / `generator.sh` 改走 `tar.gz`，不再误选 zip 导致配置工具更新失败
- `core_alive` 增加精简环境兜底：`pidof/pgrep` 不可用时扫描 `/proc`；`readlink -f` 不可用时退回普通 `readlink`；两者都没有时按 cmdline 判活；`-t` 校验进程仍排除
- `sha256sum` 坏 applet 时回退 `openssl`：覆盖 `mtun-xd` 下载校验、`mihomo-apply` 工具密码、`install.sh` 套件校验、`generator.sh` tool_hash
- `install.sh` 后台安装先实测 `setsid`；坏链接退回 `nohup`，再不行直接后台 `sh`
- `install.sh` 后台模式补充 `detached` 标记：没有可用 `setsid` / `nohup` 时明确警告“SSH 断开安装会中断”，不再误报“SSH 断开不影响”
- `mihomo-sub`：`nslookup` 坏/无结果时回退 `getent`；`jsonfilter`/`jq` 也改为实测可用，避免坏 applet 被选中后整个 DoH 解析失效
- 新增 `tests/test_compat_env.sh`：假 PATH/假 applet/假 `/proc` 模拟正常、25.12.6 类（timeout/unzip 坏 applet）、极简环境与看门狗超时，27 项通过
- 打包自检新增 5 项兼容断言，总数 244；README、CONTRIBUTING、RELEASE-CHECKLIST 同步

## 2027.01.13

### 修复

- 配置工具「载入配置文件」的 `mihomo-apply` 不再用 `command -v timeout` 判定：iStoreOS 25.12.6 等固件有 timeout applet 链接但实际未编入，执行报 `timeout: applet not found`，原先被当作 `mihomo -t rejected this config`，导致合法配置无法载入
- `mihomo-apply` 改为实测 `timeout 1 sh -c :`，不可用时用后台 `mihomo -t` + 25 秒看门狗；校验真正失败时才返回拒载，空输出会带退出码
- `mihomo-sub` 的 `doh_timeout` 同样改为实测 timeout applet，避免 25.12.6 上 DoH 端点解析被误判失败
- 打包自检新增两项断言（载入校验 / DoH 超时实测 applet），总数 239；README 计数同步

## 2027.01.12

### 修复

- 配置校验不再用 `command -v timeout` 直接判定：部分固件（如 iStoreOS 25.12.6）存在 applet 链接但未编入 `timeout`，执行时报 `timeout: applet not found`（rc=127、cfgtest 为空），原先被误判为 `config.yaml` 校验失败并阻止内核启动/继续挂 80
- 新增 `cfg_test()`：先实测 `timeout 1 sh -c :`，不可用时改用后台 `mihomo -t` + 25 秒看门狗（超时返回 124），保证没有 timeout applet 的固件也能正确校验并启动
- 打包自检新增 timeout 实测/无 `command -v timeout` 断言，总数 237；README 计数同步

## 2027.01.11

### 修复

- `setup` 在 `config.yaml` 校验失败或内核 API 未应答时不再继续挂 80 端口：避免 uhttpd 的 `proxy_prefix` 指向未启动的 9090，导致 `/ui/` 直接 502
- uhttpd 80 挂载后若 `/ui/` 健康检查仍不通，自动摘掉本次写入的 `proxy_prefix` 并重启 uhttpd，不留 502 残留（失败时提示执行 `mtun-xd expose off`）
- 配置校验失败且 `mihomo -t` 无输出时，补充退出码提示（如 137 常见于被系统终止），避免只有一句“校验未通过”
- 打包自检新增两项流程断言（校验失败/API 未应答不挂载、502 回退），总数 236；README 计数同步

## 2027.01.10

### 修复

- `file_mtime` 增加 `date -r` 回退：部分精简 OpenWrt 固件没有 `stat` applet 或 BusyBox 不支持 `stat -c %Y`，原先会返回 0，导致 `doctor` 误报 GEO 时间戳异常/几万天未更新；现优先 `stat`，失败回退 `date -r`，两者都失败才返回 0
- 打包自检新增 `file_mtime` 回退断言，总数 234；README 计数同步

## 2027.01.09

### 修复

- `doctor` 的 GEO 年龄误报：文件 mtime 为 0（常见于安装时系统时间尚未 NTP 同步，或从无时间戳归档恢复）时，原先把 `(now-0)/86400` 显示成「已 20803 天未更新」；现明确提示「GEO 数据时间戳异常（mtime=0…）」，并单独处理未来时间戳，不再输出几万天
- 安装步骤 6/6 输出规范：HAProxy helper 的机器可读 `on` 在步骤模式收成 `  ✔ on`；完成行统一为 `  ✔ MTUN-XD 安装完成`；失败仍保留原始诊断
- 打包自检新增两项断言（GEO 时间戳提示 / 安装输出缩进），总数 233；README 计数同步

## 2027.01.08

### 变更

- 安装/卸载与文档收尾：明确 `deploy/lib/mtun-lock.sh`、`tools/*`、`tests/*` 均为开发/测试源文件，不进入 apk/ipk、无需卸载清理；`tests/test_package.py` 增加安装包排除断言（231 项）
- `tools/uninstall-check.sh` 增加「开发工具未安装」「配置工具目录已清理」核对；卸载流程本身无新增运行期写盘路径
- 文档同步：`CONTRIBUTING.md` 补测试环境自检 / 锁同步命令与源文件归属；`docs/ARCHITECTURE.md` 更新仓库结构；`docs/RELEASE-CHECKLIST.md` 补两项检查
- README 自检数同步为 231；P1E 本机 14 PASS / 2 SKIP、P1 DoH 路由器 261 PASS 的口径保持不变

## 2027.01.07

### 变更

- 锁实现收敛为单一来源 `deploy/lib/mtun-lock.sh`：`tools/sync-lock.py` 在构建期注入 `install.sh` 与 `mtun-xd` 的标记块，保留两把独立锁与自包含分发；打包自检增加锁实现同步检查
- 新增 `tools/check-test-env.sh`：缺 jq/jsonfilter/openssl/pgrep、非 root、未开 P1E_NET 等环境限制分别报告，不再与代码失败混淆
- 修复 Git Bash / MSYS2 下 P1E 证书夹具：处理 openssl 的 `-subj` 路径转换与 CA 配置内的路径；本机 P1E 从 11 PASS/1 FAIL 提升为 14 PASS/2 SKIP
- LuCI 三页与生成器首页的静态内联样式收敛到共享 CSS 类（`.mh-iframe`、`.mh-hint-box`、`.mh-column`、`.mh-btn`、`.mh-pill`、`.mh-log-out` 等），保留动态状态色内联；改为 `.mh-btn.mh-card-btn` 等明确优先级，避免基类覆盖渐变背景
- 测试补充：打包自检 230 项；P1 DoH 路由器实测 261 项通过（含 URL 大小写/非法端口、A→AAAA 回退）；README 计数同步

## 2027.01.06

### 新增

- 订阅目标 DNS 支持 `A → AAAA` 回退：A 无记录时查询 AAAA，兼容单栈 IPv6 订阅源；直连用 `--resolve` 固定所选 IPv6 地址（`[addr]` 形式）；地址安全拒绝仍立即终止，不查另一族、不降级到系统解析。A 正常时行为不变，两族均无记录仍为 `502 dns-fail`

### 修复

- LuCI 生命周期清理：主题 `MutationObserver`、`matchMedia` 与 resize 监听在非 bfcache `pagehide` 时断开；维护中心升级轮询增加 token，页面离开后停止更新/递归，bfcache 恢复时保持原行为
- 文档同步：架构与 DNS 文档更新为 `A → AAAA` 口径；打包自检新增 A/AAAA 回退与页面清理断言，总数 226；README 计数同步

## 2027.01.05

### 修复

- 安装器并发与异常退出加固：`ensure_curl` / HAProxy 安装移入安装锁之后；锁接管增加 pid 写入失败回收与回读校验；`install.sh`、`mtun-xd`、`mihomo-sub` 增加 HUP 清理，避免 SSH 断线留下锁或临时文件
- `ipk_overlay` 解包前校验外层 ipk 与 `data.tar.gz` 的 tar 成员路径，拒绝绝对路径与 `..` 成员；读取成员列表失败直接拒绝，降低异常包写出目标目录的风险
- 订阅 URL 解析兼容大写 `HTTP://` / `HTTPS://`；端口必须为 1–65535，`0`、超范围和非数字端口提前拒绝；重定向 `Location` 同步支持大写协议并正确继承大写基准的 https
- 补安装器/URL 解析静态回归断言 6 项，打包自检总数 224，README 计数同步

## 2027.01.04

### 变更

- 修正 IPv6 字面量不传 `--resolve` 的注释：按 curl 7.81 实测，`[::1]` 与 `::1` 两种写法均可接受；仅因 URL 已固定地址而不再下发，避免旧注释误导

## 2027.01.03

### 新增

- 订阅拉取新增「经 TUN 拉取」（`route=proxy`）：勾选后交给本机现有 TUN / 分流发出，不下发 `--interface`、也不下发 `--resolve`；本机无 tun / utun / Meta / mihomo 网卡时在 URL 解析前返回 `409 proxy-unavailable`，不回落直连；勾选状态存 `localStorage`，输入框已有地址时勾选即拉取一次

### 修复

- 直连订阅在 TUN / fake-ip 环境必然 `502 dns-fail`：DoH 默认端点原为域名（`dns.alidns.com` / `doh.pub`），被 fake-ip 解析成假地址后连接失败；现改为字面 IP，主 `https://223.5.5.5/resolve`（AliDNS）、备 `https://120.53.53.53/dns-query`（DNSPod），跨厂商兜底
- 上一轮把 DNSPod 的 IP 版 DoH 判为「已停止服务」并换成同厂商第二个 IP：官方公告只写自 2024-09-29 起不再公开提供、并未下线，实测仍正常响应，现恢复为备用端点，文档标注无 SLA
- 代理通道交付口径不一：`409 proxy-unavailable` 正文原为「未找到本机 mihomo 代理端口」，改为如实描述 TUN 网卡缺失；订阅页勾选项与结果提示统一为「经 TUN 拉取」；`proxy-disabled` 正文改为「旧参数 route=tun 已停用，代理拉取请改用 route=proxy」，前端提示同步
- 删除端口方案遗留的死代码 `pick_proxy()` / `PROXY_OPT` / `PROXY_ARG`，以及「代理通道已移除」「直连是唯一通道」等与实现相反的注释

### 变更

- `docs/ARCHITECTURE.md` 由「直连唯一通道」改为双通道模型，补 `route=proxy` 的可用条件、通道内不锁定最终连接目标（A3-3 缺口留在此 opt-in 通道）与 `route=tun` 的停用语义
- 文档站同步：首页特性「单通道订阅拉取」改为「订阅通道可控」，`guide/import.md` 结果示例与失败码表、`config/dns.md` 的端点说明、`reference/glossary.md` 新增「经 TUN 拉取」条目
- 测试：单测新增 T1b（`route=proxy` 单次请求）与 `route=tun` 静态约束，`generator/tests/cgi/subscription.test.sh` 补 `409 proxy-unavailable` 用例，单测总数 507

## 2027.01.02

### 修复

- 订阅域名解析曾依赖系统解析器并允许明文 DNS 兜底，CNAME 链尾、fake-ip 污染与「公网 + 内网」混合结果都能绕过地址检查：现改走可信 DoH，沿 CNAME 链逐跳追到最终 A / AAAA，每跳独立校验、最多 8 跳并做循环检测，结果集必须全部通过 `ip_bad`，任一条内网地址即整次拒绝
- 解析失败时曾继续用系统解析发起请求（fail-open）：现一律 fail-closed，返回 `502 dns-fail`，不把网页或半解析结果当订阅导入
- 订阅拉取曾保留 `?route=tun` 代理通道，直连失败后自动降级到本机 mihomo 或 TUN（`tun-port` / `tun-plain`）：现收敛为单通道，`route=tun` 在鉴权后、URL 解析前返回 `409 proxy-disabled`；WAN 接口缺失或绑定失败返回 `409 direct-unavailable`
- 回环地址在无默认路由的环境被 `409 direct-unavailable` 误杀：现回环目标不再要求 WAN 接口存在，非回环目标仍 fail-closed，缺 WAN 时返回 `409 direct-unavailable`
- 回环订阅目标在 IPv6 下仍不可用：`hop_fetch` 对 `[::1]` 也传 `--resolve`，curl 以 `(49) Couldn't parse CURLOPT_RESOLVE entry` 拒收，`MIHOMO_SUB_ALLOW_LOOPBACK=1` 放行的 `::1` 实际连不通：现 IPv6 字面量不再传 `--resolve`（URL 内已是 `[地址]`，连接目标本就固定），`127.0.0.1` 与域名路径不变
- 订阅目标只查 A 记录这一限制此前未声明，文档写「追到最终 A / AAAA」与实际行为不符：单栈 IPv6 订阅源（只有 AAAA、没有 A）会拿到合法 NODATA 并按 `502 dns-fail` 拒绝，属于既有设计，本轮只改文档如实说明；经 IPv6 出口拉订阅另开 P1-3.1

### 变更

- 订阅前端单通道化：删除「经 mihomo 重试」按钮、`lastUrl` 与 `forceTun` 分支，拉取固定 `route=direct`，失败只报错不再改道；新增 `proxy-disabled` / `dns-fail` 文案，重写 `direct-unavailable` 提示
- `docs/ARCHITECTURE.md` 同步单通道模型：移除 `tun-port` / `tun-plain` 与两跳 hop2 描述，补 `proxy-disabled` / `dns-fail` / `direct-unavailable` 的触发条件；补「订阅目标只解析 A」的限制说明，并按套件列出可跑环境（Windows 上的订阅 CGI 套件不构成证据）
- 删除已失效的 `tests/test_a3_tun_dns.sh`：其依赖的 `tun_target_bad` 已随 P1-B 移除，文件必然报「未定义」，且从未进入 CI 与 `tools/check-shell.sh` 清单；`route=tun` 现由 `generator/tests/cgi/subscription.test.sh` 的 `409 proxy-disabled` 断言覆盖

### 新增

- 生成器单测 `generator/tests/unit/subscription-client.test.mjs`：覆盖单次拉取、四类失败分支与导入前缀（T1–T9），单测总数 496 → 506
- 回滚回归 `tests/test_core_rollback.sh` 由 3 条补到 6 条：新增「备份写回失败不谎称已回滚」「升级前无旧核心时如实报无版本可回滚」「下载返回成功但文件为空仍回滚且不报已装」，并用 `sleep` 桩把整轮 15 次轮询压成瞬时，套件耗时 90 秒降到 1 秒内
- 判活回归 `tests/test_core_alive.sh`（7 条）：用真实进程和真实 `/proc` 验证 `core_alive()`，覆盖 `-d` / `-f` 两种命中、带 `-t` 的校验进程被排除、同名但 exe 在别的路径被排除、命令行缺 `-d` / `-f` 不算活、无进程不算活、二进制被删除后仍算活；非 Linux 环境打印 SKIP，不计 PASS
- 服务端用例补空主机名字面量（C197–C200）：`url_parse` 对 `http://`、`http:///path`、`http://user@/x` 一律判失败，正常带端口 URL 仍解析出 `host` / `port`
- 证据套件 `tests/test_p1e_c4_tls.sh`（18 条）：C-4 回环开关两态（C209–C215）、P1-7 四类证书实连（C201–C204）、P1-6 抓包断言 TLS 目标与 DNS 查询名（C216–C218），另有 4 条静态校验 `doh_fetch` 无 `-k` / `--cacert` 且只信系统 CA。CI 挂到 `test_b1_fixes` 之后，只跑静态 / 证书 / C-4 离线段；P1-6 需 `P1E_NET=1` 在受控主机执行（共享 runner 的背景 DNS 与 443 流量会污染抓包断言），未开启或缺少 root / tcpdump 时段落记 SKIP，不计 PASS

### 说明

- 服务端用例 258 → 246：删 tun 旁路 12 条，字面量安全断言改由 `ssrf_host_bad` 直测承接（C142 / C143 / C146 / C154 / C155），C147 重定位为直连主循环判定
- 订阅 CGI 夹具迁至回环并启用 `MIHOMO_SUB_ALLOW_LOOPBACK=1`，用例 9 断言 `409 proxy-disabled`，用例 18 拆为回环 `200` 与内网 `400` 两支
- 规格 §6.3 原定归属的「CGI 夹具迁 direct + 回环跳过 `--interface`」两项前移到 P1-B，依据第九节冲突回报机制确认；`subscription.test.sh` 的 `proxy-disabled` 断言与本文档修订一并落在 P1-D
- `843027e`（lima-droid，2026-12-15 01:56:53 +0800，`.github/workflows/ci.yml` 2+/2−）为独立 CI 修提交，只把交叉编译镜像的 rootfs 对齐到 `x86_64-24.10.8`，不是对已推送批次的 amend
- `MIHOMO_SUB_DOH` 默认 `https://dns.alidns.com/resolve,https://doh.pub/dns-query`，按序整链重试：整条 CNAME 链在同一端点内完成，换端点只重跑整链，不跨端点拼接记录；地址安全拒绝与合法 NODATA 立即终止，只有传输或解析失败才换下一个端点

## 2027.01.01

### 修复

- SS / VMess 的加密方式（`cipher`）不在内核支持名单内（如 `foo-bar`）会让内核以 `unknown method` / `unsupported security type` 拒载整份配置：现按内核实际接受的名单在生成前拦截，大写写法自动归一为小写
- Snell v6 的 `psk` 不足 12 字节或超过 255 字节会被内核以 `psk length must be between 12 and 255 bytes` 拒载：现按 UTF-8 字节在生成前校验，v4 / v5 不受影响
- Hysteria2 的 `obfs` 只接受 `salamander`，且开启后必须同时配置 `obfs-password`，否则内核报 `unknown obfs type` / `missing obfs password` 并拒载整份配置：现生成前校验并归一大小写
- VLESS 的 `encryption` 只接受 `none`，其他值内核报 `invaild vless encryption value` 拒载：现生成前校验并归一大小写
- WireGuard 的 `pre-shared-key` 非合法 base64 会让内核报 `decode pre shared key` 拒载：现对节点与 `peers` 两处校验
- SS 的 2022-blake3 加密方式里 `password` 是 base64 密钥，解出长度必须与 cipher 匹配（`aes-128-gcm` 16 字节，`aes-256-gcm` / `chacha20-poly1305` 32 字节），否则内核报 `bad key length` / `decode key: illegal base64 data` 拒载整份配置：现生成前按 cipher 核对，多用户 `key:key` 同样逐段校验
- SSR 的 `cipher` / `obfs` / `protocol` 是独立于 SS 的三套名单（SSR 认 `dummy`、不认 gcm / poly1305 / 2022 系列，`protocol` 只到 `auth_chain_b`），且内核大小写敏感：现生成前按名单拦截并归一大小写，空值与缺省回落 `aes-256-cfb` / `plain` / `origin`
- SS 插件的必填项：`obfs` 的 `mode` 只接受 `http` / `tls`，`v2ray-plugin` 只接受 `websocket`，`shadow-tls` 必须有 `host` / `password` / `version`，`restls` 必须有 `version-hint` —— 缺项或值不在名单内，内核直接以 `unset fields` / `obfs mode error` 拒载整份配置：现生成前校验，`mode` 统一小写

## 2026.12.30

### 修复

- 引导 DNS（`default-nameserver`）写域名会被内核以 `default nameserver should be pure IP` 拒载整份配置：改为生成前拦截，只接受纯 IP（可带端口、可带加密 DNS 前缀）
- DNS 各组缺协议白名单：`h3://`、`foo://` 会被内核以 `unsupport scheme` 拒载；现按内核实际支持的 `udp/tcp/tls/https/quic/dhcp/system/rcode` 校验，`h3://` 直接指向 `https://<地址>/dns-query#h3=true`
- 劫持 DNS（`tun.dns-hijack`）写错不报错、被内核静默忽略（劫持失效且无提示）：现校验每项为 `[协议://]<地址>:<端口>`
- 节点名含 `: `、` #` 或与内核保留名（`DIRECT` 等）冲突时会产生内核拒载的配置：生成前断言并报错

### 变更

- 面板密码格的说明补上「空格、引号、反斜杠会被忽略」，与写盘链路一致

## 2026.12.29

### 修复

- 发版窗口里 CF 会同时缓存旧 kit 与旧 SHA256SUMS，两者自洽让摘要校验通过、实际装回旧版配置工具：`generator.sh` 与 kit 下载串接时间戳，强制回源
- 套件升级链路装完配置工具后比对 `APP_VERSION` 与套件版本，不一致即报错并提示重跑 `mtun-xd tool`，不再静默留旧版；单独执行 `mtun-xd tool` 不比对，避免套件落后时误报

## 2026.12.28

### 变更

- 配置生成器支持 Snell v6 的 `userkey`：内核顶层字段，仅 v6 输出，v4/v5 带该字段不写（内核会拒载）
- 配置生成器支持 VLESS XHTTP 的 `xhttp-opts.max-receive-buffer-per-stream`：HTTP/2 每流接收窗口，字节数
- Snell 节点补输出 `reuse: true`：此前订阅里带的 reuse 会被静默丢弃
- README 的自检项数补正为 218（此前仍写 212）

### 修复

- `userkey` 超过 255 字节时不写入（按 UTF-8 字节计，中文不按字符数算），避免内核报错、整份配置拒载
- `max-receive-buffer-per-stream` 为 0 或超出 0..2147483647 时不写入，同上
- 两个新增字段的边界都有单测覆盖，去掉护栏会直接测试红

## 2026.12.27

### 变更

- 维护中心成为统一更新入口：核心引擎、可视面板、管理套件三项在「当前」版本号后显示「有更新」，仅在有新版本时出现，不自动升级，原有升级按钮行为不变
- 最新版本走 Cloudflare Worker 的 Release 反代查询，前端不直连 GitHub
- 「有更新」徽标绝对定位在版本号右侧，不参与居中计算，加徽标后版本行仍在卡片中心

### 修复

- 「独享🌐出口」展示组体检参数补齐 `lazy: false` / `interval: 30` / `timeout: 3000`，`select` 组也能在面板里看到实时延迟
- 该组体检状态码此前按 `*` 处理，被劫持返回的 200/302 也算可用、延迟是假的：补 `expected-status: 204`，与多节点组同口径
- CF Worker 反代白名单缺本仓库，维护中心查套件最新版恒 403，且与「已是最新」表现完全相同：白名单补上本仓库，仅用于 Release 元数据比对
- 同步 `AGENTS.md` 与 `wrangler.jsonc` 的白名单说明

## 2026.12.26

### 修复

- 面板左下角「配置生成器」绿点在上游 MetaCubeXD 1.279 更新后消失：锚点此前只认 `aria-label` 里的 `Core v`，上游把版本按钮标签改成「面板 / 内核」「Panel / Kernel」后匹配不到
- 锚点改为识别「同一个 `aria-label` 内出现两个版本号」，不再依赖标签文字与中间的间隔符，同时兼容旧版 `UI / Core` 和新版 `面板 / 内核`、`Panel / Kernel`
- 未连接后端时版本按钮只有一个版本号，绿点仍按原设计不显示

## 2026.12.25

### 变更

- 维护中心卡片标题与副标题改为居中，图标固定在左上角，状态胶囊与版本号同行居中
- 卡片标题去掉主题默认的胶囊底色与阴影
- 运行日志标题右侧提示改为按整卡水平居中，不再受左侧标题长度影响；窄屏下提示换到独立一行，仍然居中

### 清理

- 移除卡片标题、日志标题处多条不起作用的样式声明

## 2026.12.24

### 变更

- 安装器与 Kwrt 适配脚本输出文案规范化：缺 uhttpd、nginx reload 失败、80 端口不通、CDN 校验失败均给出完整说明

### 修复

- 核心选包改为按完整指令集逐项校验：v3 需同时具备 avx2 / bmi1 / bmi2 / fma / f16c / lzcnt（内核报 abm）/ movbe；此前只凭 avx2 就选 v3，在有 AVX2 但缺项的老 CPU 上直接 Illegal instruction
- v2 同样逐项校验 sse4_2 / popcnt / cx16 / ssse3 / sse4_1，不满足则退到 v1
- 候选链末位固定 mihomo-linux-amd64-compatible，最保守基线兜底
## 2026.12.23

### 变更

- 配置工具内容宽度对齐维护中心：1088px，嵌在 LuCI 里时左右不再多出一层内边距
- 配置工具间距统一为 15px：步骤导航、卡片之间、规则卡到高级参数、预览卡到状态栏
- 高级参数面板在内容不足时压到状态栏上方，不再随内容高度浮动
- 未导入节点时的空态提示改为真正居中

### 修复

- 配置工具独立打开（不经 LuCI iframe）时页面没有横向内边距，窄屏下卡片直接贴屏幕边缘；独立打开恢复 1120px / 16px，内嵌布局不变
- 配置预览最后一张卡被误设 `padding-bottom: 0`，卡内正文贴住下边框

## 2026.12.22

### 变更

- 维护中心卡片接入三色主题：核心 / 面板 / 套件各自配色，图标与更新按钮随卡片主色渐变
- 维护中心主间距统一为 20px：按钮栏、卡片之间、卡片到日志
- 卡片配色、页面光晕、日志底色统一改为主题变量，明暗两套各自取色，并为不支持 `color-mix` 的 WebView 补纯色兜底
- 配置工具删除空态冗余内边距规则，无视觉变化

### 修复

- 日志空态插画此前把颜色写死在 data URI 里，深色主题下呈一块亮斑；改为跟随明暗主题取色，浅色配色与尺寸不变
- 空态判定不再比对「尚无操作记录」文案，改为真判空，清空日志后可正常回到空态

## 2026.12.21

### 变更

- 维护中心改版：三行列表改为卡片网格，标题改为「核心引擎 / 可视面板 / 管理套件」，按钮文案仍为「更新核心 / 更新面板 / 更新套件」
- 维护中心启停按钮并入内容区，与升级按钮共用同一套尺寸（36px 高 / radius 10 / 13px）
- 配置工具视觉统一：卡片圆角 12px、按钮圆角 8px、节点列表改 chip、状态栏加状态点、下拉框改自定义 caret

### 修复

- 维护中心状态栏状态点选择器由 `.status-text` 改为 `#status-text`：原先选择器选不中元素，状态点从不显示，错误/警告态也不会变色
- 补 `--accent-text` 暗色值：步骤导航选中态文字在深色底上此前仅约 1.5:1 对比度
- 补 `--mh-accent-soft`：维护中心顶部渐变不再回落为写死的蓝色，浅色主题下与绿色主色一致
- 高级参数折叠展开时不再因 `border-left` 产生 3px 位移
- 长节点名在节点列表内不再横向溢出

## 2026.12.20

### 新增

- 自定义规则支持域名后缀匹配：`*.example.com` 与 `.example.com` 生成 `DOMAIN-SUFFIX`，裸域名仍为精确 `DOMAIN`

### 修复

- IPv6 规则目标改按 IPv6 实际生效状态拦截：内网控制恒关闭；精准分流关闭时拦截并提示，开关变化立即刷新提示
- 节点名与内核保留名（`GLOBAL`、`DIRECT`、`REJECT`、`REJECT-DROP`、`PASS`、`COMPATIBLE`）或固定组名（`自动优选`、`独享🌐出口`）冲突时自动追加 ` (节点)`；移除 `cleanName` 中重复的旧逻辑，统一由 `dedupeNames` 处理

### 变更

- 生成器单元测试共 339 项
- 文档同步：域名后缀语法、IPv6 目标拦截、独享出口组生成前提、保留名改名规则

## 2026.12.19

### 新增

- 配置工具为未加入代理组的单独节点生成 `独享🌐出口` select 组，用于面板展示；规则仍直接引用节点

### 修复

- `独享🌐出口` 的健康检查地址随分流模式切换：出国 / 全局代理使用 gstatic，回国 / 国内模式使用 hicloud
- `GLOBAL` 保持系统保留组语义并隐藏，不承载单独节点

### 变更

- 生成器单元测试共 324 项

## 2026.12.18

### 修复

- `mtun-xd doctor` 残留检查：`/tmp` 那段续行断裂、文件名里的 `n` 被 `tr` 吃掉，部分文件漏报；改为逐项遍历

- 卸载清单补上按 PID 留下的 `/tmp/mtun-xd.<pid>` 运行期目录

### 变更

- 打包自检新增行尾双反斜杠护栏（共 212 项）

## 2026.12.17

### 新增

- `mtun-xd doctor` 增加残留检查：悬空软链、nginx locations 缺状态登记、HAProxy 状态与进程不一致、`/tmp` 下的安装与订阅临时物；只报不删

### 变更

- 打包自检新增 2 条断言（共 210 项）

## 2026.12.16

### 修复

- 卸载补齐：安装脚本侧留在 `/tmp` 的临时物 —— 按文档下载的 `mtun-xd-install.sh`、安装锁目录与 `/tmp/mtun-xd-install.$$` 工作目录、后台模式副本 `mtun-xd.install.sh`

### 变更

- 打包自检新增 1 条卸载断言（共 208 项）

## 2026.12.15

### 修复

- 卸载补齐：面板静态目录外的订阅前端、`/www/cgi-bin/mihomo-sub` 软链、`/tmp` 下的订阅临时文件与安装、校验、自检、包管理器日志，此前不在卸载清单
- 卸载补齐：运行期暂存目录；从 prerm 进入（`opkg remove` / `apk del`）的那条路同样清除
- 卸载补齐：nginx 那套的 `mtun-xd.locations` 与备份文件；状态文件丢失（固件刷掉登记或装到一半被打断）时也能收尾，不再留下指向已关端口的路由

### 变更

- `AGENTS.md` 卸载约定新增硬规矩：新增写盘路径必须同时更新卸载清单与自检断言
- 打包自检新增 6 条卸载断言（共 206 项）

## 2026.12.14

### 变更

- 注释、构建输出与 workflow 标签的措辞统一为书面表达，不影响任何运行行为
- 包内与 kit 内注释与仓库一致，`dist/` 随之重新生成

## 2026.12.13

### 变更

- 全仓文案规范化：`mtun-xd status` 与面板状态词统一为「未安装 / 已安装，但版本号无法读取」，失败与回退文案去除猜测式提问与口语动词
- 工具与构建输出统一为「对象 + 冒号 + 动作/值」，注释与长驻文档同步；历史记录（CHANGELOG、论坛贴）不改写
- 状态解析只认新写法；`CHANGELOG` 等历史文本保持原样

## 2026.12.12

### 修复

- 面板：上游 release 标签与包内实际版本不一致时（v1.278.0 实际打包 1.277.1），SHA-256 校验通过后按包内实际版本安装并给出警告，不再直接放弃——全新安装不会再出现装完没有面板
- 面板：安装成功的提示改为读实际安装的版本（`已装1.277.1`），不再打印上游标签，避免日志与 `mtun-xd status` 数字打架
- 面板：上游包内容与现有面板同版本时跳过替换，只重跑 `config.js`，不再每次重复下载同一份 3 MB 包
- 面板：配置工具补全收敛为 `ensure_panel_tool()`，换新面板、跳过替换、已是最新三条成功路径统一体检，缺 `index.html` / `core/render.js` / `ui.js` 或 CGI 执行位就自动补装

## 2026.12.11

### 变更

- 负载均衡组的输出名缩短：`round-robin` 输出 `轮询⚡分摊`，`consistent-hashing` 输出 `目标🚀固定`；自动组用 ⚡，自定义多节点组从 🚀 起顺延；图标仍在策略名中间，规则引用与默认出口同步换名
- 组名变化只在重新生成的配置里生效；面板按旧组名记住的节点选择会失效一次，回到默认（`store-selected`）

## 2026.12.10

### 修复

- 配置工具 CGI（`mihomo-sub`、`mihomo-apply`）统一为 755：uhttpd 以非 root 执行，644 / 744 会让「拉取订阅」报「够不着订阅拉取接口」（实际是 403）
- kit 打包按文件名授执行位时补上 `mihomo-sub`（此前只授 `mihomo-apply`，打出的 tar / zip 里是 644）
- 安装脚本 `chmod +x` 改为 `chmod 755`（不再受 umask 影响），并对已装设备的 `$UI/config` 一并修正，点「更新配置工具」即可自愈
- 发版闸门 `check-kit-dist` 增加 CGI 执行位断言，kit 权限与 uhttpd 要求不一致直接拦住发布

## 2026.12.09

### 新增

- 节点来源新增「机场订阅」：一次性手动拉取，不保存链接、不自动更新、不托管订阅；原文交给现有解析器，支持 Clash / Meta、SIP008、sing-box、JSON 链接数组、Outline
- 拉取改为两跳：先直连（强制 WAN 出口 + 指定 DNS 取真实 IPv4 + `--resolve`），直连不通用本机 mihomo（本地端口优先，退 TUN），实际走的路径在提示里可见
- 直连跳的 DNS 先走 WAN 上的 DoH，再退 HTTP DNS，最后 `nslookup` 并过滤 fake-ip；解析到内网地址一律拒绝

### 修复

- uhttpd 不传自定义 `X-Sub-Route` 头，路由改用 `?route=direct|tun` 查询串，避免 tun 请求被当成直连
- 四段域名（`sub.example.co.uk`）不再被误判成 IPv4 返回 400
- PPPoE 拨号下 WAN 接口按 route 的 `dev` 取并排除 tun 类接口，直连跳不再恒为「不可用」
- 临时文件只清 5 分钟前的，不再删掉并发请求
- 上游 403 单独映射为「订阅站拒绝访问」；上游 200 但返回网页时提示需要 IP 白名单 / 登录
- 前端单跳超时放宽到 75 秒，覆盖 DoH + DNS 回落 + 25 秒拉取

## 2026.12.08

### 优化

- 输出组名改为按策略命名的完整表述：`round-robin` 输出 `多线连接轮询⚡分摊出口`、`多线连接轮询🚀分摊出口`…，`consistent-hashing` 输出 `同一目标地址⚡固定出口`、`同一目标地址🚀固定出口`…；图标位于策略名中间，规则引用与默认出口同步映射
- 配置工具界面保持原样，仅调整生成配置中的组名
- 注意：升级后重新生成配置时，面板中原来按旧组名保存的组内选择会重置为新组名

## 2026.12.07

### 优化

- tun 的 `route-exclude-address` 改为按 IPv6 开关条件输出：`ipv6: false` 时不再写 `fc00::/7`、`fe80::/10`（mihomo 在 IPv6 关闭时会清空 tun 的 v6 地址，这两段没有可排对象），输出更干净
- 补充单测覆盖 `ipv6: false` 与「IPv6 走节点」两种形态，防止后续改动回退

## 2026.12.06

### 优化

- 输出组名改为「策略 + 图标」：自动组为 `目标固定⚡` / `轮询分摊⚡`，自定义组依次为 `目标固定🚀`、`目标固定💨`…；规则引用与默认出口同步映射，不再指向旧组名
- 组名图标统一为单码点字符，避免变体选择符导致面板显示宽度不一致
- 注意：升级后重新生成配置时，面板中原来按旧组名保存的组内选择会重置为新组名

## 2026.12.05

### 优化

- TUN 内网排除补充 CGNAT/共享地址段 `100.64.0.0/10`，避免运营商共享地址与 Tailscale 等 CGNAT 流量误入代理

## 2026.12.04

### 优化

- TUN 默认启用 GSO（`gso: true` / `gso-max-size: 65536`），降低大流量包处理开销、提升吞吐
- TUN 默认排除私网、ULA 与 link-local 网段（RFC1918 / `fc00::/7` / `fe80::/10`），避免内网流量误入代理

## 2026.12.03

### 优化

- 维护中心「更新套件」与开机自检的重装脚本改为 CF → GitHub raw 兜底，CF 不可用时不再直接失败
- 安装与升级链路统一：套件包、核心、面板、配置工具均为 CF → GitHub → ghfast.top → gh-proxy.com；版本元数据 CF `/gh-api` → `api.github.com`；官方摘要 CF → GitHub → Release digest

## 2026.12.02

### 优化

- 核心与 MetaCubeXD 改为 CF 优先：`/gh` 下载 Release 资产、`/gh-api` 获取 Release 元数据；GitHub 直连、`ghfast.top`、`gh-proxy.com` 依次兜底
- CF Worker 仅允许 MetaCubeX 三个仓库的 Release 资产与元数据，仅放行 GET / HEAD，禁止通用 GitHub 反代

## 2026.12.01

### 优化

- 配置生成：`tun.inet6-address` 按官方 TUN 模板排到路由字段之后，输出顺序与上游一致；不改变解析结果

## 2026.11.31

### 新增

- 配置工具新增「单栈 IPv6 走节点出口」：在「启用 IPv6」开启时可让 TUN 分配 IPv6 并接管 IPv6 默认路由，适合 WAN 没有 IPv6、内网使用 ULA 的场景；默认关闭，原有原生 IPv6 直连行为不受影响

## 2026.11.30

### 优化

- 配置工具：密码提示文案统一 —— 页面上只留「密码」和「面板密码」两种说法，不再出现「工具密码」这类内部术语
- 配置工具：未导入节点时收起规则卡不再依赖 CSS `:has()`，改由渲染时给 `body` 打 `no-nodes` 类，老内核行为一致

## 2026.11.29

### 修复

- 装机 / `setup` 落在开机 40 秒延迟窗口内时，挂 80 前最多等 100 秒内核 API 应答（原来 20 秒），不再因 HAProxy 健康检查拿到 503 而回滚
- 等待超过 5 秒打印一行进度（`… 80 端口：等内核 API 应答（最多 100 秒）`），100 秒窗口不再看起来像卡死

## 2026.11.28

### 修复

- 控制台升级不再往终端打包管理器流水账（`(1/6) Upgrading …`、`Purging …`），输出进 `/tmp/mtun-xd.$$/pm.log`，失败时只回显尾部
- 升级完成后按需补回 HAProxy：11.26 的 haproxy 是包依赖，升到 11.27 会被 apk/opkg 当孤儿删掉，没有 uhttpd 原始流代理的固件会在 `expose ensure` 前重新安装

## 2026.11.27

### 修复

- 移除 `haproxy` 硬依赖：iStoreOS 24.10.8 等软件源里没有 haproxy 的固件，升级不再报 `cannot find dependency haproxy`
- 80 端口适配所需的 HAProxy 改由 `install.sh` 在装包前按需安装：只有固件既没有 uhttpd 原始流代理、也没有在跑的 nginx 时才装；装不上只告警，不阻断套件安装

## 2026.11.26

### 修复

- 安装器：查版本前先确保 curl 存在，缺失时自动 `apk` / `opkg` 安装，避免误报「连不上 GitHub」
- 面板：兼容 BusyBox tar（没有 `--strip-components`），按压缩包实际层级定位 `index.html`；解压失败清理暂存目录并记录错误日志

## 2026.11.25

### 修复

- 80 端口适配（ImmortalWrt 等 uhttpd 无原始流代理的固件）：改用独立 HAProxy 实例（自有配置 / PID / init），不再读写 `/etc/haproxy.cfg`、不再停用系统或外部的 HAProxy；`off` / 卸载只停自己并还原 uhttpd，还原失败保留快照
- `bind` 按 uhttpd 原始 `listen_http` 生成，不再擅自扩大到 `0.0.0.0` / `[::]`；健康检查按实际 bind 地址探测；uhttpd 被改到非 80/8080 端口时拒绝接管
- 安装：`haproxy` 改为包依赖，干净设备首次 `apk add` 不再因嵌套事务失败；配置工具增加落盘校验（`index.html` / `core/render.js` / `ui.js` / `mihomo-apply`），铺半截会明确报错并补一次
- 安装输出：包内 `setup` 在开机延迟窗口内把等待内核的时间从 60 秒放宽到 100 秒，postinst 不再误报「安装未完成」
- 回滚：`stop_haproxy` 按配置路径识别自有进程并检查僵尸，PID 文件不再作为唯一依据；重复安装会清掉多余实例

## 2026.11.24

### 变更

- 节点来源：上传在上、粘贴链接在下；标题与标签同字号，选择文件按钮收小
- 参数设置：规则方案按内容高度，取消进阶参数贴底，卡片间距统一 14
- 基础设置拆为独立折叠层（密码 / 端口 / 日志），与进阶参数（TUN / DNS / 嗅探）分层
- 无节点时桌面自动展开基础设置、进阶保持收起；窄屏两层都收起；导入首个节点后两层收起，清空节点按当前宽度重判
- 出口策略提示精简为一行，「各网站独立节点，故障自切」移到默认出口说明下；字段标题 面板密码 → 密码

## 2026.11.23

### 变更

- 配置工具：默认组名由「智能选择」改为「自动优选」（输出 YAML 里的 proxy-group 名随之变化；
  旧配置导入仍识别旧名，不会把组名当节点）
- 配置工具：出口策略格重做——组名做主语、勾只表达「叠加轮询」，补上「需同 IP 出口」「故障自切」
- 说明：已装旧版的设备点「更新配置工具」后需重新生成配置，才会写出新组名；不影响现有配置继续运行

## 2026.11.22

### 修复

- 补 11.21 漏发的配置工具包：11.20 / 11.21 的 `dist/` 里 kit 仍是 11.20 版；
  本版重建 `mihomo-deploy.tar.gz` / `.zip`，包内 `config/state.js` 为 `v2026.11.22`
- kit 同步加闸门：`make-router-kit` 只写 OUT，进 `dist/` 必须走 `python build.py kit <OUT>`；
  CI 在提交 `dist/` 前用 `tools/check-kit-dist.py` 校验 dist kit 与源码拍平目录逐文件一致、
  且 `config/state.js` 版本等于本次版本号

## 2026.11.21

本版仅把安装器热修转正，包内容与 11.20 相同。

### 修复

- `install.sh`：`pkg-only` 标记改为「持锁后才清理、只删自己建的那份」，避免另一台安装
  进程把正在生效的标记当残留删掉、导致它的 postinst 误跑整套 setup
- `install.sh`：`core_running` 在命令行缺失/无执行位时改为返回失败（原为返回成功）
- `install.sh`：root 检查上移到后台模式分支之前，非 root 跑 `bg` 不再先报「已开始」

### 说明

- 本段对应的 `install.sh` 已于 11.20 期间**热修上线**（CF 现役 `12836ec…`），
  而 `v2026.11.20` tag 内 `dist/install.sh` 为旧版 `02dc30b9…` ⇒ **前者与线上不同源**，
  以线上为准；发版后以本版 tag 为准。

## 2026.11.20

### 修复

- 面板版本获取失败时不再冒出 `unbound` 报错：`panel_latest_ver` 的 `tags` 在 `set -u` 下
  先初始化；两个 release API 都连不上时安静返回，保留现有面板、不影响安装

## 2026.11.19

### 修复

- 安装第 6 步不再误报「80 端口未挂载」：先等 API 真应答（单点探测，20 秒硬上限），
  再判断挂载结果；内核没起来时不再空等
- 「已挂载但内核未运行」改为 warn，不再误打 ✔；`doctor` 按 `core_alive` 区分
  「/ui/ 打不开」与「内核未运行」两个原因
- 80 端口相关提示改用实际配置地址（`expose_addr`），不再写死 `127.0.0.1:9090`
- 挂载判据覆盖 uhttpd / HAProxy / nginx 三套，并校验 HAProxy 进程 / nginx 挂载点；
  失败原因（`EXPOSE_ERR`）直接显示在安装输出里

## 2026.11.18

### 修复

- 收紧内核判活：`core-state` / `core-start` / `core-stop` 统一走 `core_alive`，
  排除 `mihomo -t` 校验进程与外部 API 应答；`expose_probe` 与生成器 CGI 也先判进程

### 变更

- 手动启动且不带 `-d` / `-f` 的内核会被判「未运行」，属有意取舍
- 生成器独立部署现在必须安装套件：写盘 CGI 的判活委托给 `/usr/sbin/mtun-xd core-state`，
  否则「载入配置文件」报 `none`

## 2026.11.17

### 修复

- 加固核心运行状态识别：只认本套件自己的内核进程（可执行文件路径 + 启动参数），避免 OpenClash 等工具占用 9090 时误报「运行中」

## 2026.11.16

### 界面优化

- 配置工具：载入成功的提示精简为「已成功载入配置文件」，不再附带设备地址

## 2026.11.15

### 变更

- 三个页面共用一套布局（`common.js` 的 `C.layout()`）：标签条/页脚 margin、
  内容顶部偏移、iframe 尺寸只维护一处，删掉三份重复代码
- 维护中心「启动服务 / 停止服务」下移 10px，顶部留白与另外两页更协调
- 页面高度计算取整，避免亚像素导致的 0.4px 级差异

## 2026.11.14

### 变更

- 移除右上角悬浮的版本徽标：版本号只在维护中心「套件升级」卡片里显示
  （`当前：2026.x.y`），不再和标签条挤在一起
- 移除未使用的 `?scale=` 缩放辅助（`scaleOf` / `scaleFrame` / `applyScale`，约 80 行）：
  三个页面固定 100%，行为不变，少一个调试入口和两处 resize 监听

## 2026.11.13

### 修复

- 安装时不再预建 `/etc/mihomo/rules/`：内核写 rule-provider 缓存时会自己建父目录，
  不勾「广告拦截」的配置不该多出一个空目录
- 文档/注释纠正：广告拦截自 2026.11.05 起默认不勾（勾选后才生成 provider 与规则）

> 不改变内核行为：不自动重启、不清理内核运行时的文件。

## 2026.11.12

### 修复

- **状态显示不再误导**：
  - 内核没装 → 灰色「未安装」（以前会显示绿色「运行中」）
  - 装了但版本读不出 → 橙色「版本读不出」，文案「当前：已安装（版本读不出）」
  - 内核按真实运行态显示「运行中 / 已停止」；面板与控制台统一为「已安装 / 未安装」
  - 修复 `core-state` 与 `status` 竞态：启动状态不再把「未安装」覆写成「运行中」
- **失败原因带出来**：启停 / 升级启动失败时，日志写 `✘ 执行失败（真实原因）`，
  不再只有一句「看套件日志」；升级失败出口同样带原因与 `tail -50` 指引
- **禁用态统一**：升级按钮与启停按钮共用 `.mh-btn`，禁用时同为灰底 + `opacity .55`
  （以前升级按钮禁用后仍是品牌绿，看起来还能点）

> 视图 / 模块自愈保持 11.11 的行为不变；发版成功后会自动向 Telegram 群推送版本通知。

## 2026.11.11

### 修复

- **安装后自愈视图文件**：`menu.d` 里引用的是带戳文件名（`upgrade_20261110_9381a9`），
  该文件缺失时（回滚、kit 覆盖、手工覆盖留下的错位）用同目录不带戳的 `<name>.js` 补出，
  并清 `luci-indexcache` / `luci-modulecache`，避免菜单空白、按钮「点了没反应」
- **模块自愈**：视图里 `require mtun-xd.common_<戳>` 缺件时，用不带戳的 `common.js` 补；
  兼容不带 `as` 别名的写法与大写十六进制戳
- `postinst` 在「无需修补」时不再返回非零，避免被包管理器判成安装失败
- 打包自检 165 → 172 项（新增 7 条自愈场景，含实跑 postinst 片段的用例）

## 2026.11.10

### 维护中心显示与日志规范化

- 状态语义分开：内核走运行态（运行中 / 已停止 / 启动中 / 停止中 / 异常），
  面板与控制台走安装态（已安装 / 未安装 / 读取中），不再把「没装」画成绿色「运行中」
- 五色语义统一（绿 / 灰 / 蓝 / 橙 / 红），状态胶囊水平居中；日志只给状态值着色，
  时间戳与字段名保持正文色；`✔` 结果行按行首符号优先判绿
- 日志区：
  - 空态显示「尚无操作记录」，不再自带一行状态快照
  - 条目之间不再出现空行（CLI 收尾换行 + 页面拼接双重 trim）
  - 正文 14px / 行高 1.65，长 URL 不再被从中间劈开
  - 自动跟随仅在贴底时生效；有选区或已上翻时暂不重建，回到底部再渲染
- 「升级核心会断网几秒，失败自动回滚」常驻在「运行日志」同一排、水平居中
- 按钮统一为 30px 高、radius 6、13px/600；禁用态明确置灰（含启停按钮）
- 失败出口补全：升级启动失败、轮询超时、启停失败都会设异常胶囊并解锁按钮；
  `core-state` 查不到时不再把启停按钮永久焊死
- 窄屏（≤520px）卡片行与日志标题塌成单列，不再挤压标题
- 打包自检新增 20+ 条 UI 约束（作用域、按钮/字号、着色规则、状态语义、文案）

## 2026.11.09

### 修复

- **维护中心点「更新」没反应**：`start()` 直接引用了 `render()` 闭包里的 `btnStart`，点击瞬间抛
  `ReferenceError`，按钮还卡在禁用态。改为 `self._btnStart` / `self._btnStop`
- **点一次启停后状态永远停在「升级中…」**：`poll()` 里直接调用 `render()` 闭包里的
  `coreRefresh`，异常被当成「还没完成」无限重试。改为 `self._coreRefresh`
- 启停失败时日志带上真实原因（超时 / 被锁 / rpcd 拒绝），不再只写「看套件日志」

### 变更

- 升级日志**逐行流式输出**（后台命令 stdout 直接管道清洗），不再等结束才一次性出现
- 维护中心改版：
  - 启动 / 停止按钮收窄到 92×30，与行内按钮同高；禁用态明确置灰
  - 每行中间加状态胶囊（运行中 / 已停止 / 启动中 / 停止中 / 更新中 / 异常），水平居中
  - 状态与日志统一五色口径：绿 / 灰 / 蓝 / 橙 / 红，明暗主题共用 CSS 变量
  - 运行日志**只给状态值着色**，时间戳与「状态：」保持正文色；`✔ / ✘ / →` 结果行整行着色
- 下载页重新排版（深色卡片、安装命令一键复制、apk / ipk / 工具分区），加内嵌小徽标（favicon）
- `AGENTS.md` 新增「UI 视觉与交互规范」：最小着色、语义一致、信息层级、对齐与最小改动，
  并在打包自检里加约束（状态色明暗两套、日志只染值）

## 2026.11.08

### 修复

- **维护中心点「更新核心 / 更新面板 / 更新套件」没反应**：`start()` 里直接引用了 `render()`
  闭包里的 `btnStart`，点击瞬间抛 `ReferenceError`（按钮还卡在禁用态）。已改为
  `self._btnStart` / `self._btnStop`，并加了回归自检（裸引用会卡住打包自检）
- **升级日志要等结束才一次性出现**：后台任务先把输出写进临时文件、跑完才清洗进日志；
  改成命令 stdout 直接管道清洗（逐行 `fflush`），页面每 1.5 秒就能看到新行

### 变更

- 下载页重新排版（深色卡片、安装命令一键复制、apk / ipk / 工具分区），并加内嵌小徽标
  （favicon，不依赖额外图片文件）

## 2026.11.07

### 修复

- 维护中心的三行状态恢复一致的观感：面板、套件两行重新带「（运行中）」（上一版只保留了内核那行）

## 2026.11.06

### 修复

- **「载入配置文件」点了没反应**：日志页内部的变量名遮蔽导致点击处理直接抛异常（页面无提示、
  控制台报 `TypeError`）。这是 11.05 之后引入的回归，已修复。
- 解析：
  - SS-2022 的密钥支持 S-UI 的「服务器密钥:用户密钥」双段形态；密钥里的 `%`/空格归一化；
    长度不对（需 16/32 字节 base64）在导入时提示并跳过，不再等内核报 `illegal base64`
  - SS 密码不再二次解码；密码里带 `@` 的节点不再整条消失；同一节点不同备注只保留一条
  - SSR 的 IPv6 主机不再散架；`insecure` / `allowInsecure` 两个别名都认；ssh 缺凭据提前丢弃
  - Clash YAML 里因主机 / 端口 / 凭据被跳过的节点会计数，提示不再只说「类型不支持」
- 规则：
  - IP 段（`192.168.1.10-192.168.1.20`）展开成最小 CIDR，不再写成永不匹配的 `DOMAIN` 规则
  - 自定义规则里的内网 IP 按**来源**匹配（`SRC-IP-CIDR`），公网 IP 仍按目标（`IP-CIDR`）
  - 域名 / IP 目标校验补齐：逗号、空格、端口、通配符、FQDN 尾点、掩码越界都不再产出死规则
    或整份拒载的配置；`内网控制` 只接受 IPv4 并给出提示
- 维护中心：升级与「启动 / 停止服务」互斥，不再出现升级中把内核停掉触发回滚；停止服务后
  升级按钮立即恢复；轮询超时时状态行同步改成「超时」
- 控制面板 / 配置工具页：`panelinfo` 执行失败与「面板未启用」分开提示；探活统一 2.5 秒超时；
  IPv6 监听地址显示补方括号

### 变更

- 「载入配置文件」只对**从面板绿点或 LuCI 配置工具页进入**的会话开放；直接打开页面只有
  生成 / 下载权限（套件门里会说明）
- LuCI 服务菜单显示名改为「墨枢云境」；配置工具登录门标题改为「MTUN-XD 配置工具」
- 下载页的包名改成按 `latest.txt` 现算，发版不再需要手改
- 安装器铺页面时写入本机工具密码哈希；源码里的兜底值改成占位，拿不到 `toolhash.txt` 时
  明确提示「跑 mtun-xd tool」，不再用上游哈希兜底

### 工具链

- 固件 CI：Release 工作流失败时不编包；取不到 Release 元数据直接失败；触发面补齐
  `package/usr/share`、`deploy/`
- kit：输出目录护栏（拒绝清空仓库 / 家目录）、先写 dist 再发远端、ZIP 目录属性、
  拒绝符号链接、发布资产分页
- 打包自检新增：变量遮蔽检查、`apply.js`/`btn.js` 的 CGI 路径一致性、安装器挂载名一致性、
  `sha256.js` 哈希钉死、CHANGELOG 与版本号绑定

## 2026.11.05

### 变更

- 广告拦截改为**默认不勾**：生成器本来就不持久化设置，每次打开页面都是出厂默认，
  所以要用的人需要每次手动勾上（勾上后照常生成 rule-providers + RULE-SET）

### 移除

- 维护中心的 80 端口挂载开关（回退为 CLI：`mtun-xd expose on|off|status`）
  —— 默认安装已自动挂好，这个开关只对极少数人有用，却要重启 uhttpd、页面会短暂掉线

### 修复

- 节点解析：
  - SS 密码不再二次解码（SIP002 的密码是原文，`pa%2Fss` 不再被改成 `pa/ss`）
  - 密码里带 `@` 不再整条消失（12 处按最后一个 `@` 切分）
  - 同一节点不同备注只留一条（去重键排除 `name` / `remarks`）
  - YAML 里因主机 / 端口 / 凭据被丢弃的节点也计数，界面提示不再只说「类型不支持」
  - `insecure` 与 `allowInsecure` 两个别名都认
  - ssh 节点缺密码且无私钥时提前丢弃（不再等内核加载才报错）
  - SSR 的 IPv6 主机不再散架
- 节点渲染：
  - WireGuard `reserved` 输出数字（带引号的 `"1"` 会让 `[]uint8` 拒载整份配置）
  - hysteria2 的 `pinSHA256`（base64）能转成 `fingerprint` 的 hex，不再静默丢行
  - 只用私钥的 ssh 节点不再写空 `password`
- 固件 workflow 的 gate：取不到 Release 元数据时直接失败，不再安静跳过（会少挂固件包）
- gate 去掉「发布时间 ≤1200 秒」这半句：runner 排队超过窗口时真发版反而被跳过
- `Firmware` workflow 的触发面补回 `package/usr/sbin`、`package/etc`、`package/www`
  （这条腿编的就是 `package/` 的内容，只留 `openwrt/**` 等于不再验固件包本体）
- kit 打包：输出目录护栏（拒绝清空仓库根 / 家目录 / 盘符根）、先写 dist 再发远端、
  `SHA256SUMS` 字节序排序、目录条目补 DOS 属性位、拒绝符号链接、资产列表分页、
  ZIP/TAR 结构自检

## 2026.11.04

### 修复

- 后台升级失败不再显示成功：退出码取自真实命令，不再取管道末端的清洗器
- 首次开机 `setup` 失败不写完成标记，下次开机会重试
- 安装后的版本比对忽略 `-rN`（固件集成包不再被误判「版本没对上」）
- nginx 方案：停 uhttpd 让出 80（不再只靠 `enabled=0`）；用户原有 conf 备份到 `/etc/mihomo-kwrt-nginx.prev`，`off` 时还原
- apk / ipk 依赖补齐 `ca-bundle`、`kmod-tun`
- 删除两个 32 字节坏掉的 `.lmo`（页面没有 `_()` 词条，留着会坑以后）
- 回环分支与状态行文案纠正：不再出现「未装（读不出版本号）」「检查服务是否正常启动」这类误导

### 工具链

- `tools/check-shell.sh`：按行读路径（路径带空格不再假绿）、ShellCheck `-S error` 硬门禁、清单解析失败直接判死
- `read_lf` 支持无扩展名脚本（靠 shebang 识别），二进制文件不再被改行尾
- CI 与本地同口径：统一跑 `check-shell.sh` + 四个前端 `node --check` + 两个验收脚本
- `release_meta` 恢复 `"assets"` 校验，网关页面 / 限流错误体不会当缓存

### 新增

- 维护中心增加 80 端口开关（`expose on` / `off`），状态现问脚本，未知时提供重试入口
- 前台 resize 监听改 window 单例，来回切页不再累积

## 2026.11.03

- 后台升级失败不再显示成功（退出码取自真实命令，非管道末端的清洗器）
- 首次开机 setup 失败不写完成标记，下次开机会重试
- 安装后的版本比对忽略 `-rN`，固件集成包不再被误判为「版本没对上」
- 跳过校验开关统一为 `MIHOMO_ALLOW_UNVERIFIED`（旧名仍兼容）
- 核心候选拿不到摘要时继续试下一个，不再整次安装判死
- nginx 方案：装前备份用户原 conf 并在 `off` 时还原；不再只靠 `enabled=0` 让端口
- apk / ipk 依赖补齐 `ca-bundle`、`kmod-tun`
- `check-kit-sync.sh`、`verify-kit-digest.sh`、两个验收脚本修正（不再引用未定义变量 / 写死本机路径）
- `status` 控制台一行改为三段判断，失败诊断不再自相矛盾
- 后台日志恢复逐行实时输出（`fflush`）

## 2026.11.02

- 配置工具：页面标题改为 MTUN-XD，图标换成官方徽标（圆形透明底）

## 2026.11.01

首个版本。

- 套件包名 `luci-app-mtun-xd`，命令 `mtun-xd`
- 安装 / 升级 / 卸载 / 修复：`mtun-xd setup|console|uninstall|doctor`
- 配置工具独立滚动更新（`mtun-xd tool`）
- 下载源：Cloudflare 镜像 `mtun-xd.wxcircle.top` 优先，GitHub 回退
- 核心 / 面板从各自官方 Release 获取并校验 SHA-256
