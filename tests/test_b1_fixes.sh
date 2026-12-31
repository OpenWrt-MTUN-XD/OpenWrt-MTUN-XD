#!/bin/sh
# B1R / B1R2 批回归：卸载与升级安全 4 项
#
#   原 10 条（1-10）语义不变，B1R 增 16 条（11-26），B1R2 增 7 条（27-33），
#   B1R3 再增 5 条（34-38：回滚失败可判、strip 失败中止、nginx-only 入口），
#   B1R4 再增 4 条（39-42：uci 读取异常、add_list 失败、权限保留、helper 改后失败），
#   B1R5 再增 2 条（43-44：UCI 暂存事务边界、两处配置同时被改的回滚），
#   B1R6 再增 4 条（45-48：HAProxy 已不可逆退出时，回滚不能把 uhttpd 写回
#     「等一个已经不存在的前端」的形态），
#   B1R7 改写 32/45/47/48 并增 49-51（expose_off 顺序改为 nginx → strip →
#     HAProxy → restart；HAProxy 退出改用三重判据，不看 state 单点），
#   B1R8 改写 46/49/51 并增 52-53（三重判据仍会把「查不到」当「已退出」；
#     改为只认「我们自己调 off 且返回 0」这一个可靠信号），
#   B1R9 增 54-58（helper off() 的失败阶段契约：1 = 没进入不可逆阶段，
#     2 = 实例已停但没走完；54-56 抽真实 off() 函数体跑，57 测外层分流），
#   B1R10 改 55/58 并增 59-60（契约改成阶段语义：55 证明「配置没被改也算 2」；
#     58 证明「80 有监听但不是 uhttpd」不许判成功；60 用假 /proc + 两个真实
#     进程跑真实 pid_is_ours 判定，验证多实例部分停止仍报 1），
#   B1R11 增 62-64（restart 的返回码与「80 有人听」分开判：62 证明 restart 失败时
#     nginx 占着 80 也不许判成功；63 证明首次失败、重试成功仍要放行；64 证明
#     restart 失败且 80 空时同样保留现场），
#   B1R12 增 65-70（80 的监听者身份：65 证明 restart 成功但进程不是 uhttpd 仍要 2；
#     66 证明真接管才放行；67 证明重试时 restore 失败也算失败；68 是 mock 生效护栏；
#     69 验 listen_inodes 的端口/状态解析；70 用真实符号链接验 uhttpd_owns_80），
#   B1R13 增 71-73（71 验 inode 列表换行匹配，中间/末尾的 inode 也要命中；
#     72 验进程身份看 exe、退回 argv[0] 而不是全串包含；73 验读不到 /proc 与
#     确实没监听两种情况都判「无法确认」），
#   B1R14 增 74-77（exe 优先、删掉的可执行文件仍认、两张表分别判读取完整性、
#     多 inode 里第二个属 uhttpd 也要认出来），
#   B1R15 增 78（FD 扫描期间 PID 复用 → 不认定接管）：
#     · strip_cron_entry —— 两次 grep 的 0/1/2 分开看（读失败必须报错）；
#       同目录 mktemp 临时文件；写回后权限继承原文件；失败不留残留。
#     · strip_legacy_config_dir —— 目录里**每一项**都必须是旧 kit；出现任何未知
#       文件 / 目录 / 符号链接就整体保留（宁可留一个目录，也不删用户数据）。
#     · relink_cgi —— 核对链接**目标本身**（不是只看 -x）；源缺失时保持现状。
#     · uninstall_all —— expose_purge 失败时恢复服务原状（enable / start），
#       且因为排在所有删除之前，核心与面板都还在。
#   B1R16 增 80（HAProxy 健康判据：/ 的 401/403 不再误伤，/ui 非 2xx 或
#     /version 非 200/401 仍拒绝）。
#
# 平台说明：Git Bash（noacl 挂载）下 chmod +x 对普通文件不生效、ln -s 建不出链接。
#   因此 19/21 用函数替换（mock）验证判定逻辑，25 只在能真正执行无扩展名脚本的
#   平台跑（CI 的 ubuntu 会覆盖到）。这不是放宽标准：逻辑分支全部本地覆盖。
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/b1r.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT INT TERM

fail() { echo "FAIL: $*"; exit 1; }
ok()   { echo "  ✔ $*"; }
skip() { echo "  - SKIP: $*"; }

MTUN="$ROOT/package/usr/sbin/mtun-xd"
GEN="$ROOT/generator/deploy/generator.sh"

# 从脚本里整段抽出 `name() { ... }`
extract() {  # extract <file> <fn> <out>
    awk -v fn="$2" '
        $0 == fn "() {" { f = 1 }
        f { print }
        f && $0 == "}" { exit }
    ' "$1" > "$3"
    [ -s "$3" ] || fail "抽不出函数：$2（$1）"
}

extract "$MTUN" strip_cron_entry "$TMP/cron.fn"
extract "$MTUN" relink_cgi "$TMP/relink.fn"
extract "$MTUN" uninstall_state_snapshot "$TMP/snap.fn"
extract "$MTUN" uninstall_state_restore "$TMP/restore.fn"
extract "$MTUN" cron_restart "$TMP/cronrestart.fn"
extract "$MTUN" uhttpd_restart "$TMP/uhttpdrestart.fn"
extract "$MTUN" uci_abort_pfx "$TMP/uciabort.fn"
extract "$MTUN" expose_strip "$TMP/exposestrip.fn"
extract "$MTUN" expose_off "$TMP/exposeoff.fn"
extract "$MTUN" expose_purge "$TMP/exposepurge.fn"
extract "$GEN" strip_legacy_config_dir "$TMP/legacy.fn"

CRON_PULL='mihomo-gen-pull'
say() { :; }
# shellcheck disable=SC1090
. "$TMP/cron.fn"
. "$TMP/relink.fn"
. "$TMP/snap.fn"
. "$TMP/restore.fn"
. "$TMP/cronrestart.fn"
. "$TMP/uhttpdrestart.fn"
. "$TMP/uciabort.fn"
. "$TMP/exposestrip.fn"
. "$TMP/exposeoff.fn"
. "$TMP/exposepurge.fn"
. "$TMP/legacy.fn"

# 真机上 cron 存在；测试里默认「重启成功」，个别用例自己覆盖
cron_restart() { return 0; }
# 真机上有 /etc/init.d/uhttpd；测试里默认「重启成功」，个别用例自己覆盖
uhttpd_restart() { return 0; }
# 只抽了函数，脚本顶部的默认路径按真机值补齐（set -u 下必须都有值）
UHTTPD_CFG=/etc/config/uhttpd
NGINX_HELPER=/usr/share/mtun-xd/mihomo-kwrt-nginx.sh
NGINX_STATE=/etc/mihomo-kwrt-nginx.state
NGINX_LOC=/etc/nginx/conf.d/mtun-xd.locations
HAPROXY_HELPER=/usr/share/mtun-xd/mihomo-haproxy.sh
HAPROXY_STATE=/etc/mtun-xd.haproxy
HAPROXY_UHTTPD_BAK=/etc/mtun-xd.haproxy-uhttpd.bak
HAPROXY_CFG=/etc/mtun-xd-haproxy.cfg
HAPROXY_PID=/var/run/mtun-xd-haproxy.pid
HAPROXY_INIT=/etc/init.d/mtun-xd-haproxy
EXPOSE_BAK=/etc/config/uhttpd.mihomo-bak
EXPOSE_OFF_MARK=/etc/mtun-xd.expose-off
EXPOSE_ADDR_CACHE=/etc/mtun-xd.expose-addr
EXPOSE_STATE=/etc/mtun-xd.expose-state
EXPOSE_PFX='ui version logs traffic memory configs proxies group rules connections providers cache dns storage restart upgrade'
# 上一批可能留下的备份，先清干净，免得数错
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null

# 造一个「平台认为可执行」的文件，回显路径。Git Bash 只有 .exe 后缀算可执行，
# Linux 上普通文件 chmod +x 即可 —— 让成功路径在两种平台都能真跑。
xfile() {  # xfile <dir> <base>
    _xd=$1; _xb=$2
    for _xc in "$_xd/$_xb" "$_xd/$_xb.exe"; do
        : > "$_xc" 2>/dev/null || continue
        chmod +x "$_xc" 2>/dev/null
        if [ -x "$_xc" ]; then printf '%s\n' "$_xc"; return 0; fi
        rm -f "$_xc" 2>/dev/null
    done
    return 1
}

# 旧 kit 的全套文件（与 dist/mihomo-deploy.tar.gz 里 config/ 一致）
mk_kit() {
    _kd=$1
    mkdir -p "$_kd/core" "$_kd/vendor"
    for _kf in apply.js btn.js embed.js favicon.png gate.js index.html main.js \
               mihomo-apply mihomo-sub secret.js state.js style.css \
               subscription.js theme-hint.js ui.js; do
        : > "$_kd/$_kf"
    done
    for _kf in engines.js parsers.js render.js util.js yaml-load.js yaml.js; do
        : > "$_kd/core/$_kf"
    done
    for _kf in js-yaml.min.js sha256.js; do
        : > "$_kd/vendor/$_kf"
    done
}

echo "[1] crontab：删完还有别的行 → 保留别的行，删掉我们的"
f="$TMP/c1"
printf '%s\n' '*/5 * * * * /usr/bin/foo' '*/1 * * * * /usr/bin/mihomo-gen-pull' > "$f"
strip_cron_entry "$f"; rc=$?
[ "$rc" = 0 ] || fail "1: rc=$rc，期望 0"
grep -q '/usr/bin/foo' "$f" || fail '1: 用户自己的行被删了'
grep -q 'mihomo-gen-pull' "$f" && fail '1: 我们的行没删掉'
ok '1'

echo "[2] crontab：只有我们那一行 → 写成空文件，算成功"
f="$TMP/c2"
printf '%s\n' '*/1 * * * * /usr/bin/mihomo-gen-pull' > "$f"
strip_cron_entry "$f"; rc=$?
[ "$rc" = 0 ] || fail "2: rc=$rc，期望 0（grep -v 返回 1 是正常结果，不能当失败）"
[ -f "$f" ] || fail '2: 文件不见了（应留空文件）'
[ ! -s "$f" ] || fail '2: 期望空文件'
ok '2'

echo "[3] crontab：本来就没有我们的行 → 不动，返回 1"
f="$TMP/c3"
printf '%s\n' '*/5 * * * * /usr/bin/foo' > "$f"
sum0=$(cksum "$f")
strip_cron_entry "$f"; rc=$?
[ "$rc" = 1 ] || fail "3: rc=$rc，期望 1"
[ "$(cksum "$f")" = "$sum0" ] || fail '3: 文件被改了'
ok '3'

echo "[4] crontab：建不出临时文件（只读 / 磁盘满）→ 返回 2，原文件完好"
f="$TMP/c4"
printf '%s\n' '*/1 * * * * /usr/bin/mihomo-gen-pull' > "$f"
sum0=$(cksum "$f")
mktemp() { return 1; }
{ strip_cron_entry "$f"; } 2>/dev/null; rc=$?
unset -f mktemp
[ "$rc" = 2 ] || fail "4: rc=$rc，期望 2（写失败必须报错，不能静默覆盖）"
[ "$(cksum "$f")" = "$sum0" ] || fail '4: 写失败后原文件被改了'
ok '4'

echo "[5] crontab：第一次 grep 就读不了 → 返回 2（不能当「没有我们的行」）"
f="$TMP/c5"
printf '%s\n' '*/1 * * * * /usr/bin/mihomo-gen-pull' > "$f"
sum0=$(cksum "$f")
grep() { return 2; }
{ strip_cron_entry "$f"; } 2>/dev/null; rc=$?
unset -f grep
[ "$rc" = 2 ] || fail "5: rc=$rc，期望 2（读失败被当成 1 = 静默留下孤儿任务）"
[ "$(cksum "$f")" = "$sum0" ] || fail '5: 读失败时原文件被改了'
ok '5'

echo "[6] crontab：过滤那一步写失败 → 返回 2，原文件完好"
f="$TMP/c6"
printf '%s\n' '*/5 * * * * /usr/bin/foo' '*/1 * * * * /usr/bin/mihomo-gen-pull' > "$f"
sum0=$(cksum "$f")
_gn=0
grep() { _gn=$((_gn + 1)); [ "$_gn" -eq 1 ] && return 0; return 2; }
{ strip_cron_entry "$f"; } 2>/dev/null; rc=$?
unset -f grep
[ "$rc" = 2 ] || fail "6: rc=$rc，期望 2"
[ "$(cksum "$f")" = "$sum0" ] || fail '6: 写失败后原文件被改了'
ok '6'

echo "[7] crontab：写回后权限按原文件校正（mktemp 建的是 600）"
f="$TMP/c7"
printf '%s\n' '*/1 * * * * /usr/bin/mihomo-gen-pull' > "$f"
LOG="$TMP/c7.chmod"
: > "$LOG"
stat() { case "$3" in "$f") echo 600 ;; *) echo 644 ;; esac; }
chmod() { printf '%s %s\n' "$1" "$2" >> "$LOG"; }
strip_cron_entry "$f"; rc=$?
unset -f stat chmod
[ "$rc" = 0 ] || fail "7: rc=$rc，期望 0"
grep -q '^600 ' "$LOG" || fail "7: 没把临时文件权限校正成 600（chmod 调用：$(cat "$LOG")）"
ok '7'

echo "[8] crontab：成功路径不留临时文件"
d="$TMP/c8"; mkdir -p "$d"; f="$d/root"
printf '%s\n' '*/5 * * * * /usr/bin/foo' '*/1 * * * * /usr/bin/mihomo-gen-pull' > "$f"
strip_cron_entry "$f"
cnt=$(find "$d" -type f | wc -l | tr -d ' ')
[ "$cnt" = 1 ] || fail "8: 目录里还剩 $cnt 个文件（应只剩 root）：$(find "$d" -type f | tr '\n' ' ')"
ok '8'

echo "[9] relink_cgi：没有 kit 文件时不误报"
UI="$TMP/ui"; CGI="$TMP/cgi/mihomo-apply"; SUBCGI="$TMP/cgi/mihomo-sub"
mkdir -p "$UI/config"
relink_cgi; rc=$?
[ "$rc" = 0 ] || fail "9: rc=$rc，期望 0"
ok '9'

echo "[10] 卸载顺序：expose_purge 必须在「删除核心」之前"
p=$(grep -n '^    expose_purge$' "$MTUN" | head -1 | cut -d: -f1)
d=$(grep -n 'rm -f "\$BIN" "\$BIN.bak"' "$MTUN" | head -1 | cut -d: -f1)
[ -n "$p" ] || fail '10: 找不到 expose_purge 调用'
[ -n "$d" ] || fail '10: 找不到删除核心那一行'
[ "$p" -lt "$d" ] || fail "10: expose_purge@$p 不在删除核心@$d 之前"
ok "10（purge@$p < 删核心@$d）"

echo "[11] 旧配置目录：index.html + custom.yaml（用户自己的）→ 保留"
mkdir -p "$TMP/lc4"
: > "$TMP/lc4/index.html"; : > "$TMP/lc4/custom.yaml"
strip_legacy_config_dir "$TMP/lc4"
[ -d "$TMP/lc4" ] || fail '11: 目录里有不认识的文件，整目录却被删了'
[ -f "$TMP/lc4/custom.yaml" ] || fail '11: custom.yaml 被删了'
ok '11'

echo "[12] 旧配置目录：整套 kit + 用户自己的子目录 → 保留"
mk_kit "$TMP/lc5"
mkdir -p "$TMP/lc5/mydata"; : > "$TMP/lc5/mydata/rules.yaml"
strip_legacy_config_dir "$TMP/lc5"
[ -f "$TMP/lc5/mydata/rules.yaml" ] || fail '12: 用户子目录被删了'
[ -f "$TMP/lc5/index.html" ] || fail '12: kit 也在，说明整目录被动了'
ok '12'

echo "[13] 旧配置目录：整套 kit、没有别的东西 → 认作残留，删"
mk_kit "$TMP/lc6"
strip_legacy_config_dir "$TMP/lc6"
[ ! -d "$TMP/lc6" ] || fail '13: 纯旧 kit 目录没清掉（白名单漏了文件？）'
ok '13'

echo "[14] 旧配置目录：kit 里混进一个符号链接 → 保留"
mk_kit "$TMP/lc7"
if ln -s /etc "$TMP/lc7/extlink" 2>/dev/null && [ -L "$TMP/lc7/extlink" ]; then
    strip_legacy_config_dir "$TMP/lc7"
    [ -d "$TMP/lc7" ] || fail '14: 目录里有符号链接，整目录却被删了'
    ok '14'
    rm -f "$TMP/lc7/extlink"
else
    skip '14：本平台建不出符号链接（Git Bash noacl），CI 上覆盖'
fi

echo "[15] relink_cgi：旧链接指着上一版文件 → 重指到 kit 上的真文件"
rm -rf "$TMP/r15"; mkdir -p "$TMP/r15/ui/config"
UI="$TMP/r15/ui"
CGI=$(xfile "$TMP/r15" "apply") || fail '15: 造不出可执行目标'
: > "$UI/config/mihomo-apply"
LDB="$TMP/links.db"
printf '%s\t%s\n' "/old/version/mihomo-apply" "$CGI" > "$LDB"
ln() { printf '%s\t%s\n' "$2" "$3" >> "$LDB"; }
readlink() { awk -F'\t' -v d="$1" '$2 == d { print $1 }' "$LDB" | tail -1; }
relink_cgi; rc=$?
got=$(readlink "$CGI")
unset -f ln readlink
[ "$rc" = 0 ] || fail "15: rc=$rc，期望 0"
[ "$got" = "$UI/config/mihomo-apply" ] || fail "15: 链接没重指到新目标（现在指 $got）"
ok '15'

echo "[16] relink_cgi：目标对了但文件不可执行 → 返回 1"
rm -rf "$TMP/r16"; mkdir -p "$TMP/r16/ui/config"
UI="$TMP/r16/ui"
CGI="$TMP/r16/not-exec"
: > "$UI/config/mihomo-apply"
printf '%s\t%s\n' "$UI/config/mihomo-apply" "$CGI" > "$LDB"
ln() { printf '%s\t%s\n' "$2" "$3" >> "$LDB"; }
readlink() { awk -F'\t' -v d="$1" '$2 == d { print $1 }' "$LDB" | tail -1; }
relink_cgi; rc=$?
unset -f ln readlink
[ "$rc" = 1 ] || fail "16: rc=$rc，期望 1（-x 不成立不能当成功）"
ok '16'

echo "[17] relink_cgi：kit 里没有源文件 → 不动、不报错"
rm -rf "$TMP/r17"; mkdir -p "$TMP/r17/ui/config"
UI="$TMP/r17/ui"
: > "$TMP/r17/ln.calls"
ln() { echo "called" >> "$TMP/r17/ln.calls"; }
relink_cgi; rc=$?
unset -f ln
[ "$rc" = 0 ] || fail "17: rc=$rc，期望 0（没装这套功能不算失败）"
[ ! -s "$TMP/r17/ln.calls" ] || fail '17: 源文件不在还去动了链接'
ok '17'

echo "[18] 卸载中止：先拍服务状态再动 expose_purge"
s=$(grep -n 'uninstall_state_snapshot$' "$MTUN" | head -1 | cut -d: -f1)
[ -n "$s" ] || fail '18: 找不到 uninstall_state_snapshot 调用'
[ "$s" -lt "$p" ] || fail "18: snapshot@$s 不在 expose_purge@$p 之前（失败时就没状态可恢复）"
ok "18（snapshot@$s < purge@$p）"

echo "[19] 卸载中止：失败分支必须恢复服务"
seg=$(sed -n "${p},$((p + 28))p" "$MTUN")
printf '%s\n' "$seg" | grep -Fq 'uninstall_state_restore' \
    || fail '19: expose_purge 失败分支里没有 uninstall_state_restore'
ok '19'

echo "[20] 卸载中止：enable / start 都必须受「原本开着」守卫"
blk=$(sed -n '/^uninstall_state_restore() {/,/^}/p' "$MTUN")
printf '%s\n' "$blk" | grep -Fq '[ "${_u_mh_run:-0}" = 1 ] && "$_u_init2" start' \
    || fail '20: start 没受 _u_mh_run 守卫（会把原本停着的核心起起来）'
printf '%s\n' "$blk" | grep -Fq '[ "${_u_mh_en:-0}" = 1 ] && "$_u_init2" enable' \
    || fail '20: enable 没受 _u_mh_en 守卫'
printf '%s\n' "$blk" | grep -Fq '[ "${_u_sc_en:-0}" = 1 ]' \
    || fail '20: 自检脚本的 enable 没受 _u_sc_en 守卫'
ok '20'

echo "[21] 卸载中止行为：运行中 → enable + start；原本停止 → 不 start"
: > "$TMP/probe"; chmod +x "$TMP/probe" 2>/dev/null
if [ -x "$TMP/probe" ]; then
    UD="$TMP/u21"; mkdir -p "$UD/init" "$UD/rcd"
    printf '#!/bin/sh\necho "$1" >> "%s"\n' "$UD/mh.calls" > "$UD/init/mihomo"
    printf '#!/bin/sh\necho "$1" >> "%s"\n' "$UD/sc.calls" > "$UD/init/selfcheck"
    chmod +x "$UD/init/mihomo" "$UD/init/selfcheck"
    : > "$UD/rcd/S99mihomo"; : > "$UD/rcd/S95mtun-xd-selfcheck"

    core_alive() { return 0; }
    uninstall_state_snapshot "$UD/init/mihomo" "$UD/rcd" "$UD/init/selfcheck"
    [ "$_u_mh_en" = 1 ] || fail '21: 没认出「开机自启」'
    [ "$_u_mh_run" = 1 ] || fail '21: 没认出「正在运行」'
    [ "$_u_sc_en" = 1 ] || fail '21: 没认出「自检开机自启」'
    uninstall_state_restore "$UD/init/mihomo" "$UD/init/selfcheck"
    grep -qx enable "$UD/mh.calls" || fail '21: 没恢复自启'
    grep -qx start  "$UD/mh.calls" || fail '21: 没把核心起回来'
    grep -qx enable "$UD/sc.calls" || fail '21: 没恢复自检自启'

    : > "$UD/mh.calls"; : > "$UD/sc.calls"
    core_alive() { return 1; }
    uninstall_state_snapshot "$UD/init/mihomo" "$UD/rcd" "$UD/init/selfcheck"
    [ "$_u_mh_run" = 0 ] || fail '21: 停止状态被记成运行'
    uninstall_state_restore "$UD/init/mihomo" "$UD/init/selfcheck"
    grep -qx start "$UD/mh.calls" && fail '21: 原本停着的核心被起起来了'
    unset -f core_alive
    ok '21'
else
    skip '21：本平台执行不了无扩展名脚本（Git Bash noacl），CI（ubuntu）覆盖'
fi

echo "[22] 旧配置目录：套件认不出的布局（只有 core/ 没有 index.html）→ 保留"
mkdir -p "$TMP/lc8/core"
: > "$TMP/lc8/core/render.js"
strip_legacy_config_dir "$TMP/lc8"
[ -f "$TMP/lc8/core/render.js" ] || fail '22: 没有 kit 特征文件的目录被删了'
ok '22'

echo "[23] 旧配置目录：kit + 一个空目录 → 保留（未知目录也是用户的东西）"
mk_kit "$TMP/lc9"
mkdir -p "$TMP/lc9/spare"
strip_legacy_config_dir "$TMP/lc9"
[ -d "$TMP/lc9/spare" ] || fail '23: 多出来的空目录让整目录被删了'
ok '23'

echo "[24] 旧配置目录：用户自己的子目录（里面放配置）→ 保留"
mkdir -p "$TMP/lc10/sub"
: > "$TMP/lc10/index.html"; : > "$TMP/lc10/sub/config.yaml"
strip_legacy_config_dir "$TMP/lc10"
[ -f "$TMP/lc10/sub/config.yaml" ] || fail '24: 子目录里的用户配置被删了'
ok '24'

echo "[25] relink_cgi：两条都在且都通 → 返回 0"
rm -rf "$TMP/r25"; mkdir -p "$TMP/r25/ui/config"
UI="$TMP/r25/ui"
CGI=$(xfile "$TMP/r25" "apply") || fail '25: 造不出可执行目标'
SUBCGI=$(xfile "$TMP/r25" "sub") || fail '25: 造不出可执行目标'
: > "$UI/config/mihomo-apply"; : > "$UI/config/mihomo-sub"
LDB="$TMP/links2.db"; : > "$LDB"
ln() { printf '%s\t%s\n' "$2" "$3" >> "$LDB"; }
readlink() { awk -F'\t' -v d="$1" '$2 == d { print $1 }' "$LDB" | tail -1; }
relink_cgi; rc=$?
unset -f ln readlink
[ "$rc" = 0 ] || fail "25: rc=$rc，期望 0（两条都该通）"
ok '25'

echo "[26] relink_cgi：链接建不上、旧目标本身可执行 → 仍要返回 1"
# 这是只看 `-x` 会漏掉的形态：上一版的文件还在、也有执行位，ln 失败没覆盖，
# 页面照常打开，点「载入配置文件」打到的是旧脚本。必须比目标。
rm -rf "$TMP/r26"; mkdir -p "$TMP/r26/ui/config"
UI="$TMP/r26/ui"
CGI=$(xfile "$TMP/r26" "apply") || fail '26: 造不出可执行目标'
: > "$UI/config/mihomo-apply"
LDB="$TMP/links3.db"
printf '%s\t%s\n' "/old/version/mihomo-apply" "$CGI" > "$LDB"
ln() { return 1; }
readlink() { awk -F'\t' -v d="$1" '$2 == d { print $1 }' "$LDB" | tail -1; }
relink_cgi; rc=$?
unset -f ln readlink
[ "$rc" = 1 ] || fail "26: rc=$rc，期望 1（-x 能过，但链接还指着旧文件）"
ok '26'

echo "[27] 旧配置目录：find 报失败、却吐了半份清单 → 目录与文件全部保留"
mkdir -p "$TMP/lc11"
: > "$TMP/lc11/index.html"; : > "$TMP/lc11/state.js"
find() {
    # 关键形态：列出一条就报错。不检查退出码时，这份残缺清单会被当成完整清单，
    # 白名单一看全对，整目录就被删了 —— 用户另外那些文件跟着没了。
    case "$1" in
        "$TMP/lc11") printf '%s\n' "$TMP/lc11/index.html" ;;
        *) : ;;
    esac
    return 1
}
strip_legacy_config_dir "$TMP/lc11"
unset -f find
[ -f "$TMP/lc11/index.html" ] || fail '27: find 报失败时目录被删了'
[ -f "$TMP/lc11/state.js" ] || fail '27: find 报失败时文件被删了'
ok '27'

echo "[28] 旧配置目录：清单临时文件建不出 → 保留"
mkdir -p "$TMP/lc12"
: > "$TMP/lc12/index.html"
mktemp() { return 1; }
strip_legacy_config_dir "$TMP/lc12"
unset -f mktemp
[ -f "$TMP/lc12/index.html" ] || fail '28: 清单写不出时目录被删了'
ok '28'

echo "[29] cron 重启失败 → 返回 3（文件已换，不能报「原文件未改动」）"
f="$TMP/c29"
printf '%s\n' '*/5 * * * * /usr/bin/foo' '*/1 * * * * /usr/bin/mihomo-gen-pull' > "$f"
cron_restart() { return 1; }
strip_cron_entry "$f"; rc=$?
cron_restart() { return 0; }
[ "$rc" = 3 ] || fail "29: rc=$rc，期望 3（重启失败不能报 2）"
grep -q 'mihomo-gen-pull' "$f" && fail '29: 文件没换成（我们的行还在）'
grep -q '/usr/bin/foo' "$f" || fail '29: 用户自己的行被删了'
ok '29'

echo "[30] 换名失败 → 返回 2，且不动 cron"
f="$TMP/c30"
printf '%s\n' '*/1 * * * * /usr/bin/mihomo-gen-pull' > "$f"
sum0=$(cksum "$f")
: > "$TMP/c30.calls"
cron_restart() { echo called >> "$TMP/c30.calls"; return 0; }
mv() { return 1; }
{ strip_cron_entry "$f"; } 2>/dev/null; rc=$?
unset -f mv
cron_restart() { return 0; }
[ "$rc" = 2 ] || fail "30: rc=$rc，期望 2"
[ ! -s "$TMP/c30.calls" ] || fail '30: 换名都没成就去重启 cron 了'
[ "$(cksum "$f")" = "$sum0" ] || fail '30: 原文件被改了'
ok '30'

echo "[31] expose_purge：HAProxy 失败 → uhttpd 配置回滚，返回 1"
PD="$TMP/p31"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
HAPROXY_UHTTPD_BAK="$PD/hub"; HAPROXY_CFG="$PD/hc"; HAPROXY_PID="$PD/hp"; HAPROXY_INIT="$PD/hi"
EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"; EXPOSE_STATE="$PD/es"
: > "$EXPOSE_BAK"; : > "$EXPOSE_STATE"
# ⚠️ 在子 shell 里替换 expose_off：直接 unset 会把 source 进来的真实现一起删掉，
#    后面的用例就调用不到它了。
(
    expose_off() { printf 'half-changed\n' > "$UHTTPD_CFG"; return 1; }
    expose_strip() { return 1; }
    expose_purge >/dev/null 2>&1
); rc=$?
[ "$rc" = 1 ] || fail "31: rc=$rc，期望 1"
[ "$(cat "$UHTTPD_CFG")" = orig ] || fail "31: uhttpd 配置没回滚（现在是 $(cat "$UHTTPD_CFG")）"
[ -f "$EXPOSE_STATE" ] || fail '31: 失败时不该清状态文件（重试还要用）'
ok '31'

echo "[32] expose_off：HAProxy 没退出 → 返回 1，不误报成功"
HAPROXY_STATE="$TMP/p32.state"; : > "$HAPROXY_STATE"
HAPROXY_HELPER="$TMP/no-such-helper"
NGINX_HELPER="$TMP/no-such-nginx"; NGINX_STATE="$TMP/no-such-nginx.state"
EXPOSE_ADDR_CACHE="$TMP/p32.ec"; EXPOSE_BAK="$TMP/p32.eb"; EXPOSE_OFF_MARK="$TMP/p32.em"
: > "$TMP/p32.strip"
(
    expose_strip() { echo called >> "$TMP/p32.strip"; return 0; }
    expose_off >/dev/null 2>&1
); rc=$?
[ "$rc" = 1 ] || fail "32: rc=$rc，期望 1"
[ -s "$TMP/p32.strip" ] || fail '32: 新顺序下 strip 应在 HAProxy 之前执行'
[ -f "$HAPROXY_STATE" ] || fail '32: HAProxy 失败时状态被动了'
ok '32'
echo "[33] expose_purge：正常路径 → 返回 0，状态文件清掉"
PD="$TMP/p33"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"      # 不存在；nginx 也没有 → 只剩 strip 这一条路
EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"; EXPOSE_STATE="$PD/es"
HAPROXY_UHTTPD_BAK="$PD/hub"; HAPROXY_CFG="$PD/hc"; HAPROXY_PID="$PD/hp"; HAPROXY_INIT="$PD/hi"
: > "$EXPOSE_BAK"; : > "$EXPOSE_STATE"; : > "$HAPROXY_UHTTPD_BAK"; : > "$HAPROXY_CFG"
( expose_strip() { return 0; }; expose_purge >/dev/null 2>&1 ); rc=$?
[ "$rc" = 0 ] || fail "33: rc=$rc，期望 0"
[ ! -f "$EXPOSE_STATE" ] || fail '33: 成功路径没清状态文件'
[ ! -f "$HAPROXY_CFG" ] || fail '33: 成功路径没清 HAProxy 配置'
ok '33'

echo "[34] expose_purge：回滚时 cp 失败 → 备份保留，返回 4（不是 1）"
PD="$TMP/p34"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"; NGINX_LOC="$PD/ng"
EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"; EXPOSE_STATE="$PD/es"
: > "$EXPOSE_STATE"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
(
    expose_off() { printf 'half\n' > "$UHTTPD_CFG"; return 1; }
    _cpn=0
    cp() { _cpn=$((_cpn + 1)); [ "$_cpn" -ge 2 ] && return 1; command cp "$@"; }
    expose_purge >/dev/null 2>&1
); rc=$?
n=$(ls /tmp/mtun-uhttpd.* 2>/dev/null | wc -l | tr -d ' ')
[ "$rc" = 4 ] || fail "34: rc=$rc，期望 4（回滚失败不能报「已回滚」的 1）"
[ "$n" -ge 1 ] || fail '34: 回滚失败时备份被删了 —— 现场没了，管理员没法手工恢复'
[ "$(cat "$UHTTPD_CFG")" = half ] || fail '34: 期望配置停在未回滚状态'
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '34'

echo "[35] expose_purge：配置写回成功但 uhttpd 重启失败 → 备份保留，返回 4"
PD="$TMP/p35"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"; NGINX_LOC="$PD/ng"
EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"; EXPOSE_STATE="$PD/es"
: > "$EXPOSE_STATE"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
(
    expose_off() { printf 'half\n' > "$UHTTPD_CFG"; return 1; }
    uhttpd_restart() { return 1; }
    expose_purge >/dev/null 2>&1
); rc=$?
n=$(ls /tmp/mtun-uhttpd.* 2>/dev/null | wc -l | tr -d ' ')
[ "$rc" = 4 ] || fail "35: rc=$rc，期望 4（服务没恢复不能算回滚完成）"
[ "$(cat "$UHTTPD_CFG")" = orig ] || fail "35: 配置没写回（现在是 $(cat "$UHTTPD_CFG")）"
[ "$n" -ge 1 ] || fail '35: 重启失败时备份被删了'
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '35'

echo "[36] expose_strip 失败（uci 不可用）→ 不清状态文件，返回 1"
PD="$TMP/p36"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"; NGINX_LOC="$PD/ng"
EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"; EXPOSE_STATE="$PD/es"
: > "$EXPOSE_STATE"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
( expose_strip() { return 2; }; expose_purge >/dev/null 2>&1 ); rc=$?
[ "$rc" = 1 ] || fail "36: rc=$rc，期望 1"
[ -f "$EXPOSE_STATE" ] || fail '36: strip 失败还把状态记录清了（重试就没依据）'
[ "$(cat "$UHTTPD_CFG")" = orig ] || fail '36: strip 失败后配置没回到原样'
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '36'

echo "[37] 成功路径 uhttpd 重启失败 → 返回 5，不误报成功"
PD="$TMP/p37"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"; NGINX_LOC="$PD/ng"
EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"; EXPOSE_STATE="$PD/es"
: > "$EXPOSE_STATE"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
(
    expose_strip() { return 0; }
    uhttpd_restart() { return 1; }
    expose_purge >/dev/null 2>&1
); rc=$?
[ "$rc" = 5 ] || fail "37: rc=$rc，期望 5（配置已改未生效，不能报 0）"
[ -f "$EXPOSE_STATE" ] || fail '37: 服务没重启还把状态清了'
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '37'

echo "[38] nginx-only 环境（无 HAPROXY_STATE）→ 必须走到 nginx helper；失败时状态保留"
PD="$TMP/p38"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"                      # 故意不存在：只有 nginx
NGINX_STATE="$PD/ngs"; : > "$NGINX_STATE"
NGINX_LOC="$PD/ngl"; printf 'old-loc\n' > "$NGINX_LOC"
NGINX_HELPER=$(xfile "$PD" "nginxhelper") || fail '38: 造不出 nginx helper'
printf '#!/bin/sh\necho called >> "%s"\nexit 1\n' "$PD/ng.calls" > "$NGINX_HELPER"
EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"; EXPOSE_STATE="$PD/es"
: > "$EXPOSE_STATE"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
expose_purge >/dev/null 2>&1; rc=$?
[ -s "$PD/ng.calls" ] || fail '38: nginx-only 环境没调用 nginx helper（入口条件把这条路径漏了）'
[ "$rc" = 1 ] || fail "38: rc=$rc，期望 1（已回滚）"
[ -f "$NGINX_STATE" ] || fail '38: 失败时 nginx 状态文件被清了'
[ "$(cat "$NGINX_LOC")" = old-loc ] || fail '38: nginx locations 没回滚'
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '38'

echo "[39] expose_strip：uci 在，但 uhttpd.main 读不出来 → 返回 2（不是「没有我们的条」）"
: > "$TMP/s39.calls"
uci() {
    case "$2" in
        get) return 1 ;;
        *)   echo "$*" >> "$TMP/s39.calls"; return 0 ;;
    esac
}
expose_strip; rc=$?
unset -f uci
[ "$rc" = 2 ] || fail "39: rc=$rc，期望 2（读取异常被当成 1 = 静默放行）"
ok '39'

echo "[40] expose_strip：add_list 中途失败 → 返回 2，且不去 commit"
: > "$TMP/s40.calls"
EXPOSE_STATE="$TMP/s40.state"; rm -f "$EXPOSE_STATE"   # 没有 state 文件 → 按名字判
uci() {
    case "$2" in
        get)      return 0 ;;
        show)     printf "%s\n" "uhttpd.main.proxy_prefix='/ui=http://127.0.0.1:9090' '/myapp=http://x'"; return 0 ;;
        delete)   echo delete >> "$TMP/s40.calls"; return 0 ;;
        add_list) echo "add $3" >> "$TMP/s40.calls"; return 1 ;;
        commit)   echo commit >> "$TMP/s40.calls"; return 0 ;;
    esac
    return 0
}
expose_strip; rc=$?
unset -f uci
[ "$rc" = 2 ] || fail "40: rc=$rc，期望 2（add_list 失败还 commit = 条目丢一半）"
grep -q '^commit' "$TMP/s40.calls" && fail '40: add_list 失败后仍然 commit 了'
ok '40'

echo "[41] 备份与回滚保留原权限（644 → 回滚后仍 644）"
PD="$TMP/p41"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig\n' > "$UHTTPD_CFG"
chmod 644 "$UHTTPD_CFG" 2>/dev/null
# 先探平台有没有真权限位（Git Bash noacl 下 chmod 是空操作）
probe="$TMP/p41.probe"; : > "$probe"; chmod 600 "$probe" 2>/dev/null
p0=$(stat -c %a "$probe" 2>/dev/null)
rm -f "$probe"
if [ "$p0" = 600 ]; then
    HAPROXY_STATE="$PD/hs"; NGINX_LOC="$PD/ng"
    EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
    EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"
    rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
    (
        expose_off() { printf 'half\n' > "$UHTTPD_CFG"; chmod 600 "$UHTTPD_CFG" 2>/dev/null; return 1; }
        expose_purge >/dev/null 2>&1
    ); rc=$?
    m1=$(stat -c %a "$UHTTPD_CFG" 2>/dev/null)
    [ "$m1" = 644 ] || fail "41: 回滚后权限从 644 变成 $m1（备份/回滚必须用 -p）"
    [ "$rc" = 1 ] || fail "41: rc=$rc，期望 1"
    rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
    ok '41（真跑权限）'
else
    # 权限位在本平台不生效（Git Bash noacl），退化为核对四处都必须带 -p
    grep -qF 'cp -p "$_upcfg" "$_upbak"' "$MTUN" || fail '41: 备份 uhttpd 没用 -p'
    grep -qF 'cp -p "$NGINX_LOC" "$_ngbak"' "$MTUN" || fail '41: 备份 nginx 没用 -p'
    grep -qF 'cp -p "$_upbak" "$_upcfg"' "$MTUN" || fail '41: 回滚 uhttpd 没用 -p'
    grep -qF 'cp -p "$_ngbak" "$NGINX_LOC"' "$MTUN" || fail '41: 回滚 nginx 没用 -p'
    ok '41（本平台无权限位，改为核对 -p；CI 上真跑）'
fi

echo "[42] nginx helper 先改 locations 再失败 → 原内容恢复、状态保留"
PD="$TMP/p42"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"                      # 不存在：只有 nginx
NGINX_STATE="$PD/ngs"; : > "$NGINX_STATE"
NGINX_LOC="$PD/ngl"; printf 'old-loc\n' > "$NGINX_LOC"
NGINX_HELPER=$(xfile "$PD" "nginxhelper2") || fail '42: 造不出 nginx helper'
printf '#!/bin/sh\nprintf "clobbered\\n" > "%s"\nexit 1\n' "$NGINX_LOC" > "$NGINX_HELPER"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
expose_purge >/dev/null 2>&1; rc=$?
[ "$(cat "$NGINX_LOC")" = old-loc ] || fail "42: helper 改完就失败，locations 没恢复（现在是 $(cat "$NGINX_LOC")）"
[ -f "$NGINX_STATE" ] || fail '42: 失败时 nginx 状态文件被清了'
[ "$rc" = 1 ] || fail "42: rc=$rc，期望 1"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '42'

echo "[43] add_list 中途失败 → 暂存区不残留、别人的待提交项保留、后续 commit 不带上去"
STAGE="$TMP/s43.stage"
printf 'proxy_prefix /old-entry\nother=keep\n' > "$STAGE"
: > "$TMP/s43.calls"
_n=0
uci() {
    case "$2" in
        get)   return 0 ;;
        show)  printf "%s\n" "uhttpd.main.proxy_prefix='/ui=http://127.0.0.1:9090' '/myapp=http://x' '/beta=http://y'"; return 0 ;;
        delete) echo delete >> "$TMP/s43.calls"; sed -i '/^proxy_prefix/d' "$STAGE"; return 0 ;;
        add_list)
            _n=$((_n + 1))
            echo "add$_n $3" >> "$TMP/s43.calls"
            [ "$_n" -ge 2 ] && return 1
            echo "proxy_prefix $3" >> "$STAGE"; return 0 ;;
        revert)
            # 模拟真实语义：revert 到 option 级只丢这一项，整份 revert 才清全部
            echo "revert $3" >> "$TMP/s43.calls"
            if [ "$3" = "uhttpd.main.proxy_prefix" ]; then
                sed -i '/^proxy_prefix/d' "$STAGE"
            else
                : > "$STAGE"
            fi
            return 0 ;;
        commit) echo commit >> "$TMP/s43.calls"; return 0 ;;
    esac
    return 0
}
EXPOSE_STATE="$TMP/s43.state"; rm -f "$EXPOSE_STATE"
expose_strip; rc=$?
[ "$rc" = 2 ] || fail "43: rc=$rc，期望 2"
grep -q '^add1 ' "$TMP/s43.calls" || fail '43: 第一条 add_list 没成功，测的不是「中途失败」'
grep -q '^add2 ' "$TMP/s43.calls" || fail '43: 第二条 add_list 没被调用'
grep -q '^revert ' "$TMP/s43.calls" || fail '43: 中途失败后没有回滚暂存（残留下次会被 commit 带上去）'
grep -q '^proxy_prefix ' "$STAGE" && fail "43: 暂存区还留着我们的条目：$(cat "$STAGE")"
grep -q '^other=keep' "$STAGE" || fail '43: 别人的待提交修改被一起清掉了（不能整份 revert）'
grep -q '^commit' "$TMP/s43.calls" && fail '43: 失败后仍然 commit 了'
# 后续任何一次 commit 都不能把我们的条目带上去
uci commit uhttpd >/dev/null 2>&1
grep -q '^proxy_prefix ' "$STAGE" && fail '43: 后续 commit 又把残留条目带回来了'
unset -f uci
ok '43'

echo "[44] nginx helper 同时改 locations 与 uhttpd 配置后失败 → 两处都恢复"
PD="$TMP/p44"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig-uhttpd\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"                      # 不存在：只有 nginx
NGINX_STATE="$PD/ngs"; : > "$NGINX_STATE"
NGINX_LOC="$PD/ngl"; printf 'old-loc\n' > "$NGINX_LOC"
NGINX_HELPER=$(xfile "$PD" "nginxhelper3") || fail '44: 造不出 nginx helper'
printf '#!/bin/sh\nprintf "clobbered-loc\\n" > "%s"\nprintf "clobbered-uhttpd\\n" > "%s"\nexit 1\n' \
    "$NGINX_LOC" "$UHTTPD_CFG" > "$NGINX_HELPER"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/em"; EXPOSE_ADDR_CACHE="$PD/ec"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
expose_purge >/dev/null 2>&1; rc=$?
[ "$(cat "$NGINX_LOC")" = old-loc ] || fail "44: locations 没恢复（现在是 $(cat "$NGINX_LOC")）"
[ "$(cat "$UHTTPD_CFG")" = orig-uhttpd ] || fail "44: uhttpd 配置没恢复（现在是 $(cat "$UHTTPD_CFG")）"
[ -f "$NGINX_STATE" ] || fail '44: 失败时 nginx 状态文件被清了'
[ "$rc" = 1 ] || fail "44: rc=$rc，期望 1"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '44'

echo "[45] HAProxy off 成功 + uhttpd 重启失败 → 返回 5，不把 helper 恢复的配置改回旧备份"
PD="$TMP/p45"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
NGINX_LOC="$PD/ngl"                 # 不存在：只有 HAProxy 这一条路
NGINX_STATE="$PD/ngs"               # 不存在
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
HAPROXY_HELPER=$(xfile "$PD" "hph45") || fail '45: 造不出 haproxy helper'
# 真实的 off 成功就是这样：恢复 uhttpd 到 install 前的 80 监听，然后删掉自己的 state
printf '#!/bin/sh\nprintf "restored-uhttpd\\n" > "%s"\nrm -f "%s"\nexit 0\n' \
    "$UHTTPD_CFG" "$HAPROXY_STATE" > "$HAPROXY_HELPER"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
HAPROXY_UHTTPD_BAK="$PD/hub"; HAPROXY_CFG="$PD/hc"; HAPROXY_PID="$PD/hp"; HAPROXY_INIT="$PD/hi"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
( uhttpd_restart() { return 1; }
  uci() { case "$2" in get) return 0 ;; esac; return 1; }
  expose_purge >/dev/null 2>&1 ); rc=$?
[ "$rc" = 5 ] || fail "45: rc=$rc，期望 5（已摘条目但服务未重启，卸载继续）"
[ "$(cat "$UHTTPD_CFG")" = restored-uhttpd ] \
    || fail "45: uhttpd 被写回了旧备份（现在是 $(cat "$UHTTPD_CFG")）—— HAProxy 已不存在，80 会没人监听"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '45'
echo "[46] nginx 失败 → purge 回滚 uhttpd 与 locations，HAProxy 未被触碰"
PD="$TMP/p46"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
NGINX_LOC="$PD/ngl";    printf 'orig-loc\n'     > "$NGINX_LOC"
NGINX_STATE="$PD/ngs";  : > "$NGINX_STATE"
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
: > "$PD/calls"
NGINX_HELPER=$(xfile "$PD" "ngx46") || fail '46: 造不出 nginx helper'
printf '#!/bin/sh\necho nginx >> "%s"\nprintf "clobbered-loc\\n" > "%s"\nexit 1\n' \
    "$PD/calls" "$NGINX_LOC" > "$NGINX_HELPER"
HAPROXY_HELPER=$(xfile "$PD" "hph46") || fail '46: 造不出 haproxy helper'
printf '#!/bin/sh\necho haproxy >> "%s"\nexit 0\n' "$PD/calls" > "$HAPROXY_HELPER"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
HAPROXY_UHTTPD_BAK="$PD/hub"; HAPROXY_CFG="$PD/hc"; HAPROXY_PID="$PD/hp"; HAPROXY_INIT="$PD/hi"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
expose_purge >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ] || fail "46: rc=$rc，期望 1"
[ "$(cat "$UHTTPD_CFG")" = haproxy-mode ] \
    || fail "46: uhttpd 没按备份回滚（$(cat "$UHTTPD_CFG")）"
[ "$(cat "$NGINX_LOC")" = orig-loc ] || fail "46: locations 没恢复（$(cat "$NGINX_LOC")）"
[ -f "$HAPROXY_STATE" ] || fail '46: HAProxy 失败时状态文件被删了'
grep -q '^haproxy' "$PD/calls" && fail '46: nginx 失败时 HAProxy helper 不该被调用'
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '46'
echo "[47] strip 失败（uci 坏）→ HAProxy 未执行，uhttpd 按备份回滚"
PD="$TMP/p47"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
NGINX_LOC="$PD/ngl"                 # 不存在
NGINX_STATE="$PD/ngs"               # 不存在
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
HAPROXY_HELPER=$(xfile "$PD" "hph47") || fail '47: 造不出 haproxy helper'
printf '#!/bin/sh\necho haproxy >> "%s"\nexit 0\n' "$PD/calls" > "$HAPROXY_HELPER"
: > "$PD/calls"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
HAPROXY_UHTTPD_BAK="$PD/hub"; HAPROXY_CFG="$PD/hc"; HAPROXY_PID="$PD/hp"; HAPROXY_INIT="$PD/hi"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
uci() { return 1; }
expose_purge >/dev/null 2>&1; rc=$?
unset -f uci
[ "$rc" = 1 ] || fail "47: rc=$rc，期望 1（已回滚）"
[ "$(cat "$UHTTPD_CFG")" = haproxy-mode ] \
    || fail "47: strip 失败时 uhttpd 应回到卸载前（现在是 $(cat "$UHTTPD_CFG")）"
[ -f "$HAPROXY_STATE" ] || fail '47: HAProxy 状态被动了'
grep -q '^haproxy' "$PD/calls" && fail '47: strip 失败后仍然执行了 HAProxy helper'
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '47'
echo "[48] expose_off：strip 失败 → HAProxy helper 一步都不许执行"
PD="$TMP/p48"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig-uhttpd\n' > "$UHTTPD_CFG"
NGINX_LOC="$PD/ngl";    printf 'orig-loc\n'    > "$NGINX_LOC"
NGINX_STATE="$PD/ngs";  : > "$NGINX_STATE"
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
: > "$PD/calls"
HAPROXY_HELPER=$(xfile "$PD" "hph48") || fail '48: 造不出 haproxy helper'
printf '#!/bin/sh\necho haproxy >> "%s"\nexit 0\n' "$PD/calls" > "$HAPROXY_HELPER"
NGINX_HELPER=$(xfile "$PD" "ngx48") || fail '48: 造不出 nginx helper'
printf '#!/bin/sh\necho nginx >> "%s"\nexit 0\n' "$PD/calls" > "$NGINX_HELPER"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
uci() { return 1; }          # strip 读失败 → 返回 2
expose_off >/dev/null 2>&1; rc=$?
unset -f uci
[ "$rc" = 1 ] || fail "48: rc=$rc，期望 1"
grep -q '^nginx' "$PD/calls" || fail '48: nginx helper 应在 strip 之前执行'
grep -q '^haproxy' "$PD/calls" && fail '48: strip 失败后仍然执行了 HAProxy helper'
[ -f "$HAPROXY_STATE" ] || fail '48: HAProxy 状态被动了'
ok '48'
echo "[49] 三阶段顺序：nginx → strip → haproxy，共用同一份调用日志"
PD="$TMP/p49"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig-uhttpd\n' > "$UHTTPD_CFG"
NGINX_LOC="$PD/ngl";    printf 'orig-loc\n'    > "$NGINX_LOC"
NGINX_STATE="$PD/ngs";  : > "$NGINX_STATE"
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
LOG="$PD/calls"; : > "$LOG"
NGINX_HELPER=$(xfile "$PD" "ngx49") || fail '49: 造不出 nginx helper'
printf '#!/bin/sh\necho nginx >> "%s"\nexit 0\n' "$LOG" > "$NGINX_HELPER"
HAPROXY_HELPER=$(xfile "$PD" "hph49") || fail '49: 造不出 haproxy helper'
printf '#!/bin/sh\necho haproxy >> "%s"\nexit 0\n' "$LOG" > "$HAPROXY_HELPER"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
( expose_strip() { echo strip >> "$LOG"; return 0; }
  expose_off >/dev/null 2>&1 ); rc=$?
[ "$rc" = 0 ] || fail "49: rc=$rc，期望 0"
_seq=$(tr '\n' ' ' < "$LOG")
[ "$_seq" = "nginx strip haproxy " ] \
    || fail "49: 三阶段顺序不对：[$_seq]，期望 [nginx strip haproxy ]"
ok '49'
echo "[50] nginx 失败 → HAProxy helper 不得执行（不可逆的一步不能被提前触发）"
PD="$TMP/p50"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'orig-uhttpd\n' > "$UHTTPD_CFG"
NGINX_LOC="$PD/ngl";    printf 'orig-loc\n'    > "$NGINX_LOC"
NGINX_STATE="$PD/ngs";  : > "$NGINX_STATE"
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
: > "$PD/calls"
NGINX_HELPER=$(xfile "$PD" "ngx50") || fail '50: 造不出 nginx helper'
printf '#!/bin/sh\necho nginx >> "%s"\nprintf "clobbered\\n" > "%s"\nexit 1\n' \
    "$PD/calls" "$NGINX_LOC" > "$NGINX_HELPER"
HAPROXY_HELPER=$(xfile "$PD" "hph50") || fail '50: 造不出 haproxy helper'
printf '#!/bin/sh\necho haproxy >> "%s"\nexit 0\n' "$PD/calls" > "$HAPROXY_HELPER"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
expose_off >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ] || fail "50: rc=$rc，期望 1"
grep -q '^haproxy' "$PD/calls" && fail '50: nginx 失败后仍然执行了 HAProxy helper'
[ -f "$HAPROXY_STATE" ] || fail '50: HAProxy 状态被动了'
ok '50'

echo "[51] 查不到 HAProxy 状态 → 不许判定已退出，uhttpd 仍按备份回写"
PD="$TMP/p51"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
NGINX_LOC="$PD/ngl"                 # 不存在
NGINX_STATE="$PD/ngs"               # 不存在
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
HAPROXY_HELPER="$PD/no-such-helper" # 连查询手段都没有
HAPROXY_PID="$PD/hp"                # PID 文件不存在
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
HAPROXY_UHTTPD_BAK="$PD/hub"; HAPROXY_CFG="$PD/hc"; HAPROXY_INIT="$PD/hi"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
# strip 失败的同时 state 凭空消失 —— 「查不到」不等于「已退出」
( expose_strip() { rm -f "$HAPROXY_STATE"; return 2; }
  expose_purge >/dev/null 2>&1 ); rc=$?
[ "$rc" = 1 ] || fail "51: rc=$rc，期望 1"
[ "$(cat "$UHTTPD_CFG")" = haproxy-mode ] \
    || fail "51: state 查不到就把 uhttpd 留在半截状态（$(cat "$UHTTPD_CFG")）"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '51'

echo "[52] nginx、strip 都成功 → HAProxy 被实际调用且失败 → 回滚 uhttpd、状态保留"
PD="$TMP/p52"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
NGINX_LOC="$PD/ngl";    printf 'orig-loc\n'     > "$NGINX_LOC"
NGINX_STATE="$PD/ngs";  : > "$NGINX_STATE"
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
: > "$PD/calls"
NGINX_HELPER=$(xfile "$PD" "ngx52") || fail '52: 造不出 nginx helper'
printf '#!/bin/sh\necho nginx >> "%s"\nexit 0\n' "$PD/calls" > "$NGINX_HELPER"
HAPROXY_HELPER=$(xfile "$PD" "hph52") || fail '52: 造不出 haproxy helper'
printf '#!/bin/sh\necho haproxy >> "%s"\nexit 1\n' "$PD/calls" > "$HAPROXY_HELPER"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
HAPROXY_UHTTPD_BAK="$PD/hub"; HAPROXY_CFG="$PD/hc"; HAPROXY_PID="$PD/hp"; HAPROXY_INIT="$PD/hi"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
uci() { case "$2" in get) return 0 ;; esac; return 1; }
expose_purge >/dev/null 2>&1; rc=$?
unset -f uci
[ "$rc" = 1 ] || fail "52: rc=$rc，期望 1"
grep -q '^haproxy' "$PD/calls" || fail '52: HAProxy helper 没被实际调用'
[ "$(cat "$UHTTPD_CFG")" = haproxy-mode ] \
    || fail "52: HAProxy 失败后 uhttpd 没回滚（$(cat "$UHTTPD_CFG")）"
[ "$(cat "$NGINX_LOC")" = orig-loc ] || fail "52: locations 没恢复"
[ -f "$HAPROXY_STATE" ] || fail '52: HAProxy 失败时状态文件被删了'
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '52'

echo "[53] HAProxy helper 改了配置、删了 state 再返回失败 → 仍按「未确认退出」回滚"
PD="$TMP/p53"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
NGINX_LOC="$PD/ngl"                 # 不存在
NGINX_STATE="$PD/ngs"               # 不存在
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
HAPROXY_HELPER=$(xfile "$PD" "hph53") || fail '53: 造不出 haproxy helper'
# 半执行后失败：改了 uhttpd、删了 state，然后 return 1
printf '#!/bin/sh\nprintf "half-broken\\n" > "%s"\nrm -f "%s"\nexit 1\n' \
    "$UHTTPD_CFG" "$HAPROXY_STATE" > "$HAPROXY_HELPER"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
HAPROXY_UHTTPD_BAK="$PD/hub"; HAPROXY_CFG="$PD/hc"; HAPROXY_PID="$PD/hp"; HAPROXY_INIT="$PD/hi"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
uci() { case "$2" in get) return 0 ;; esac; return 1; }
expose_purge >/dev/null 2>&1; rc=$?
unset -f uci
[ "$rc" = 1 ] || fail "53: rc=$rc，期望 1"
[ "$(cat "$UHTTPD_CFG")" = haproxy-mode ] \
    || fail "53: state 被删就当成已退出、把 half-broken 留下了（$(cat "$UHTTPD_CFG")）"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '53'

# ── B1R9：helper 的 off() 失败阶段契约 ─────────────────────────────────
# 抽的是真实函数体（deploy/mihomo-haproxy.sh 的 off()），不是 mock 返回值。
# 只把写死的 /etc/init.d/uhttpd 换成桩、sleep 换成空操作，其余一行没改。
HP_SRC="$ROOT/deploy/mihomo-haproxy.sh"
OFF_FN="$TMP/hp_off.fn"
awk '/^(off|current_listens|current_has_http80|listen_inodes|inode_hit|pid_is_uhttpd|uhttpd_owns_80)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
    | sed 's#/etc/init.d/uhttpd restart#initd_uhttpd_restart#g' > "$OFF_FN"
[ -s "$OFF_FN" ] || fail 'B1R9: 抽不出 helper 的 off()'
grep -q '^            return 2' "$OFF_FN" || fail 'B1R9: off() 里没有阶段 2 的返回'

echo "[54] helper 准备阶段失败（实例没停掉）→ 返回 1，state 与 uhttpd 都是原样"
PD="$TMP/p54"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { return 1; }
  restore_uhttpd() { printf 'TOUCHED\n' > "$UHTTPD_CFG"; return 0; }
  uhttpd_has_8080() { return 1; }
  initd_uhttpd_restart() { return 0; }
  netstat() { return 1; }
  sleep() { :; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 1 ] || fail "54: rc=$rc，期望 1（未进入不可逆阶段）"
[ "$(cat "$UHTTPD_CFG")" = haproxy-mode ] || fail '54: 准备阶段失败却改了 uhttpd'
[ -f "$STATE" ] || fail '54: 准备阶段失败却删了 state'
[ -f "$UHTTPD_BAK" ] || fail '54: 准备阶段失败却删了快照'
[ ! -s "$PD/init.log" ] || fail '54: 准备阶段失败却动了自启动'
ok '54'

echo "[55] helper 停了实例、restore_uhttpd 什么都没改就返回 0 → 仍然返回 2"
PD="$TMP/p55"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  # uhttpd 本来就不在 8080 时 restore_uhttpd 第一行就 return 0，什么都没改。
  # 契约必须能容纳这种情况：进了不可逆阶段就是 2，不能因为「配置恰好没变」降级成 1。
  restore_uhttpd() { return 0; }
  uhttpd_has_8080() { return 0; }
  initd_uhttpd_restart() { return 1; }
  netstat() { return 1; }
  sleep() { :; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 2 ] || fail "55: rc=$rc，期望 2（已进入不可逆阶段）"
[ "$(cat "$UHTTPD_CFG")" = haproxy-mode ] \
    || fail '55: 这个用例前提就是「配置没被改」，现在被改了，结论不成立'
grep -qx enable "$PD/init.log" || fail '55: 没尝试把实例拉回（enable）'
grep -qx start  "$PD/init.log" || fail '55: 没尝试把实例拉回（start）'
[ -f "$UHTTPD_BAK" ] || fail '55: 失败路径把快照删了'
ok '55'
echo "[56] helper 停了实例、uhttpd 也退不回安装前 → 返回 2"
PD="$TMP/p56"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  restore_uhttpd() { printf 'listen-80-no-proxy\n' > "$UHTTPD_CFG"; return 1; }
  uhttpd_has_8080() { return 1; }              # 已经不在 8080
  initd_uhttpd_restart() { return 1; }
  netstat() { return 1; }                      # 80 始终没人听
  sleep() { :; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 2 ] || fail "56: rc=$rc，期望 2"
[ -f "$UHTTPD_BAK" ] || fail '56: 失败路径把快照删了'
ok '56'

echo "[57] 外层收到 helper 的 2 → 不回写旧配置、返回 6、备份保留"
PD="$TMP/p57"; mkdir -p "$PD"
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
HAPROXY_STATE="$PD/hs"; : > "$HAPROXY_STATE"
HAPROXY_HELPER=$(xfile "$PD" "hph57") || fail '57: 造不出 helper'
# 真实 helper 走到不可逆失败时就是这样：实例停了、listen 已被改成 80、返回 2
printf '#!/bin/sh\nprintf "listen-80-only\\n" > "%s"\nrm -f "%s"\nexit 2\n' \
    "$UHTTPD_CFG" "$HAPROXY_STATE" > "$HAPROXY_HELPER"
NGINX_LOC="$PD/ngl"; NGINX_STATE="$PD/ngs"
EXPOSE_STATE="$PD/es"; : > "$EXPOSE_STATE"
EXPOSE_ADDR_CACHE="$PD/eac"; EXPOSE_BAK="$PD/eb"; EXPOSE_OFF_MARK="$PD/eom"
HAPROXY_UHTTPD_BAK="$PD/hub"; HAPROXY_CFG="$PD/hc"; HAPROXY_PID="$PD/hp"; HAPROXY_INIT="$PD/hi"
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
uci() { case "$2" in get) return 0 ;; esac; return 1; }
expose_purge >/dev/null 2>&1; rc=$?
unset -f uci
[ "$rc" = 6 ] || fail "57: rc=$rc，期望 6（未敢回滚，不是回滚失败）"
[ "$(cat "$UHTTPD_CFG")" = listen-80-only ] \
    || fail "57: 把旧配置写回去了（$(cat "$UHTTPD_CFG")）—— 80 会没人听"
[ -n "$EXPOSE_ROLLBACK_BAK" ] || fail '57: 没留下备份路径'
rm -f /tmp/mtun-uhttpd.* /tmp/mtun-ngloc.* 2>/dev/null
ok '57'

echo "[58] 80 有监听但 uhttpd 配置里没有 80 → 不能判定成功，必须保留快照"
PD="$TMP/p58"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  restore_uhttpd() { printf 'listen-8080\n' > "$UHTTPD_CFG"; return 0; }
  uhttpd_has_8080() { return 1; }
  initd_uhttpd_restart() { return 0; }
  # 80 上确实有人在听，但不是 uhttpd（比如用户自己装的 nginx）
  netstat() { printf 'tcp 0 0 0.0.0.0:80 0.0.0.0:* LISTEN\n'; }
  sleep() { :; }
  uci() { case "$1 $2" in "-q get") printf '0.0.0.0:8080\n'; return 0 ;; esac; return 1; }
  # 身份检查放行，逼着 current_has_http80 自己做判断
  uhttpd_owns_80() { return 0; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 2 ] || fail "58: rc=$rc，期望 2（80 上的监听不是 uhttpd）"
[ -f "$UHTTPD_BAK" ] || fail '58: 把快照删了'
[ -f "$STATE" ] || fail '58: 把状态文件删了'
[ -f "$INIT" ] || fail '58: 把自启脚本删了'
[ -f "$CFG" ] || fail '58: 把配置删了'
grep -qx disable "$PD/init.log" 2>/dev/null && fail '58: 不该关自启动'
ok '58'

echo "[59] 完整成功对照组：配置含 80 + 80 有监听 → 返回 0，现场全清"
PD="$TMP/p59"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  restore_uhttpd() { printf 'listen-80\n' > "$UHTTPD_CFG"; return 0; }
  uhttpd_has_8080() { return 1; }
  initd_uhttpd_restart() { return 0; }
  netstat() { printf 'tcp 0 0 0.0.0.0:80 0.0.0.0:* LISTEN\n'; }
  sleep() { :; }
  uci() { case "$1 $2" in "-q get") printf '0.0.0.0:80\n'; return 0 ;; esac; return 1; }
  uhttpd_owns_80() { return 0; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 0 ] || fail "59: rc=$rc，期望 0"
[ ! -f "$STATE" ] || fail '59: 成功路径没删 state'
[ ! -f "$UHTTPD_BAK" ] || fail '59: 成功路径没删快照'
[ ! -f "$CFG" ] || fail '59: 成功路径没删 cfg'
[ ! -f "$INIT" ] || fail '59: 成功路径没删 init'
grep -qx disable "$PD/init.log" || fail '59: 成功路径没关自启动'
ok '59'

echo "[60] 多实例：一个已经停了、另一个还活着 → 返回 1，uhttpd/快照/自启都不动"
PD="$TMP/p60"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"

# 两个真实进程 + 假 PROCROOT。识别逻辑（扫 /proc、读 cmdline 比对 $CFG、
# 僵尸判断）全部跑真实代码，只把 kill 换成本用例的受控桩。
PROCROOT="$PD/proc"; mkdir -p "$PROCROOT"
# 两个真实进程由子 shell 派生（父进程不是本脚本），杀掉时不会有作业通知
( sleep 60 >/dev/null 2>&1 & echo $! > "$PD/pa.pid" )
( sleep 60 >/dev/null 2>&1 & echo $! > "$PD/pb.pid" )
PA=$(cat "$PD/pa.pid"); PB=$(cat "$PD/pb.pid")
[ -n "$PA" ] && [ -n "$PB" ] || fail '60: 造不出两个真实进程'
mkdir -p "$PROCROOT/$PA" "$PROCROOT/$PB"
printf 'haproxy\0-f\0%s\0' "$CFG" > "$PROCROOT/$PA/cmdline"
printf 'haproxy\0-f\0%s\0' "$CFG" > "$PROCROOT/$PB/cmdline"
printf '%s (haproxy) S 1 1 1 0 -1 0 0 0 0 0\n' "$PA" > "$PROCROOT/$PA/stat"
printf '%s (haproxy) S 1 1 1 0 -1 0 0 0 0 0\n' "$PB" > "$PROCROOT/$PB/stat"

STOP_FN="$TMP/hp_stop.fn"
awk '/^(pid_alive|pid_is_ours|stop_haproxy)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
    | sed -e 's#"/proc/#"$PROCROOT/#g' \
          -e 's# /proc/# $PROCROOT/#g' \
          -e 's#sleep 1#:#g' \
          -e 's#kill -9 "\$p"#fake_kill -9 "$p"#g' \
          -e 's#kill "\$p"#fake_kill "$p"#g' > "$STOP_FN"
[ -s "$STOP_FN" ] || fail '60: 抽不出 stop_haproxy'
grep -q 'pid_is_ours' "$STOP_FN" || fail '60: 存活判定没走 pid_is_ours（PID 复用会误判）'

# 只让 PA 被真的杀掉；PB 收到信号但活着（模拟「怎么都停不掉」的那个）
fake_kill() {
    if [ "$1" = "-9" ]; then _kp="$2"; else _kp="$1"; fi
    [ "$_kp" = "$PA" ] && kill -9 "$PA" 2>/dev/null
    return 0
}

( . "$STOP_FN"; stop_haproxy ) >/dev/null 2>&1
rc=$?
kill -0 "$PB" 2>/dev/null || fail '60: 本该活着的实例被杀了'
kill -0 "$PA" 2>/dev/null && fail '60: 本该停掉的实例还活着'
[ "$rc" = 1 ] || fail "60: rc=$rc，期望 1（还有一个实例没停掉）"
[ "$(cat "$UHTTPD_CFG")" = haproxy-mode ] || fail '60: 改动了 uhttpd 配置'
[ -f "$UHTTPD_BAK" ] || fail '60: 删了快照'
[ -f "$STATE" ] || fail '60: 删了状态文件'
[ -f "$PID" ] || fail '60: 失败路径删了 PID 文件'
[ ! -s "$PD/init.log" ] || fail '60: 动了自启动'
kill -9 "$PA" "$PB" 2>/dev/null || true
ok '60'

echo "[61] PID 复用：进程活着但 cmdline 已不是我们的 → 不算自己的，不 -9、判成功"
PD="$TMP/p61"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init";       : > "$INIT"

# 真实进程 + 假 cmdline 文件：一开始写着「是我们那个实例」，
# 收到 TERM 之后改写成别的程序的命令行（模拟 PID 被复用 / 已 exec 成别人）。
# 判定必须读 cmdline 才能发现它已经不是我们的了 —— 只 kill -0 会把它当自己人。
PROCROOT="$PD/proc"; mkdir -p "$PROCROOT"
( sleep 60 >/dev/null 2>&1 & echo $! > "$PD/px.pid" )
PX=$(cat "$PD/px.pid")
[ -n "$PX" ] || fail '61: 造不出真实进程'
mkdir -p "$PROCROOT/$PX"
printf 'haproxy\0-f\0%s\0' "$CFG" > "$PROCROOT/$PX/cmdline"
printf '%s (haproxy) S 1 1 1 0 -1 0 0 0 0 0\n' "$PX" > "$PROCROOT/$PX/stat"

KL="$PD/kill.log"; : > "$KL"
fake_kill() {
    if [ "$1" = "-9" ]; then _kp="$2"; _sig=9; else _kp="$1"; _sig=15; fi
    echo "$_sig $_kp" >> "$KL"
    [ "$_kp" = "$PX" ] || return 0
    if [ "$_sig" = 15 ]; then
        printf 'nginx\0-g\0daemon off;\0' > "$PROCROOT/$PX/cmdline"
        return 0
    fi
    kill -9 "$PX" 2>/dev/null
    return 0
}

( . "$STOP_FN"; stop_haproxy ) >/dev/null 2>&1
rc=$?
[ "$rc" = 0 ] || fail "61: rc=$rc，期望 0（剩下那个 PID 已经不是 HAProxy）"
! grep -q "^9 $PX\$" "$KL" || fail '61: 对已经换了主人的 PID 上了 -9'
kill -0 "$PX" 2>/dev/null || fail '61: 无关进程被杀了'
[ ! -f "$PID" ] || fail '61: 判定成功后没删 PID 文件'
kill -9 "$PX" 2>/dev/null || true
ok '61'

echo "[62] uhttpd restart 失败但 nginx 占着 80 → 不许判成功，快照保留"
PD="$TMP/p62"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  # restore 成功、配置里确实有 80 —— 所以 current_has_http80 会通过
  restore_uhttpd() { printf 'listen-80\n' > "$UHTTPD_CFG"; return 0; }
  uhttpd_has_8080() { return 1; }
  initd_uhttpd_restart() { return 1; }   # 一次都没起来
  # 身份检查就算放行，restart 失败也不许判成功 —— 两条判据各管各的
  uhttpd_owns_80() { return 0; }
  # 80 上有人听，但那是用户自装的 nginx
  netstat() { printf 'tcp 0 0 0.0.0.0:80 0.0.0.0:* LISTEN\n'; }
  sleep() { :; }
  uci() { case "$1 $2" in "-q get") printf '0.0.0.0:80\n'; return 0 ;; esac; return 1; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 2 ] || fail "62: rc=$rc，期望 2（restart 失败，80 上的监听不是 uhttpd）"
[ -f "$UHTTPD_BAK" ] || fail '62: 把快照删了'
[ -f "$STATE" ] || fail '62: 把状态文件删了'
[ -f "$INIT" ] || fail '62: 把自启脚本删了'
[ -f "$CFG" ] || fail '62: 把配置删了'
grep -qx disable "$PD/init.log" 2>/dev/null && fail '62: 不该关自启动'
ok '62'

echo "[63] 首次 restart 失败、重试成功 → 返回 0，现场正常清理"
PD="$TMP/p63"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  restore_uhttpd() { printf 'listen-80\n' > "$UHTTPD_CFG"; return 0; }
  uhttpd_has_8080() { return 1; }
  # 第一次失败，重试成功：failed 必须被重新评估成 0，否则会白白返回 2
  initd_uhttpd_restart() {
      _n=$(($(cat "$PD/rc.n" 2>/dev/null || echo 0) + 1))
      echo "$_n" > "$PD/rc.n"
      [ "$_n" -ge 2 ]
  }
  netstat() { printf 'tcp 0 0 0.0.0.0:80 0.0.0.0:* LISTEN\n'; }
  sleep() { :; }
  uci() { case "$1 $2" in "-q get") printf '0.0.0.0:80\n'; return 0 ;; esac; return 1; }
  uhttpd_owns_80() { return 0; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 0 ] || fail "63: rc=$rc，期望 0（重试成功就该放行）"
[ ! -f "$STATE" ] || fail '63: 成功路径没删 state'
[ ! -f "$UHTTPD_BAK" ] || fail '63: 成功路径没删快照'
[ ! -f "$CFG" ] || fail '63: 成功路径没删 cfg'
[ ! -f "$INIT" ] || fail '63: 成功路径没删 init'
grep -qx disable "$PD/init.log" || fail '63: 成功路径没关自启动'
ok '63'

echo "[64] uhttpd restart 失败、80 无人监听 → 返回 2，快照保留"
PD="$TMP/p64"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  restore_uhttpd() { printf 'listen-80\n' > "$UHTTPD_CFG"; return 0; }
  uhttpd_has_8080() { return 1; }
  initd_uhttpd_restart() { return 1; }
  netstat() { return 1; }                # 80 上没人听
  sleep() { :; }
  uci() { case "$1 $2" in "-q get") printf '0.0.0.0:80\n'; return 0 ;; esac; return 1; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 2 ] || fail "64: rc=$rc，期望 2（80 没人听）"
[ -f "$UHTTPD_BAK" ] || fail '64: 把快照删了'
[ -f "$STATE" ] || fail '64: 把状态文件删了'
grep -qx disable "$PD/init.log" 2>/dev/null && fail '64: 不该关自启动'
ok '64'

echo "[65] restart 成功、配置含 80、80 有人听，但监听者不是 uhttpd → 返回 2"
PD="$TMP/p65"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  restore_uhttpd() { printf 'listen-80\n' > "$UHTTPD_CFG"; return 0; }
  uhttpd_has_8080() { return 1; }
  initd_uhttpd_restart() { return 0; }          # 报文成功
  netstat() { printf 'tcp 0 0 0.0.0.0:80 0.0.0.0:* LISTEN\n'; }
  sleep() { :; }
  uci() { case "$1 $2" in "-q get") printf '0.0.0.0:80\n'; return 0 ;; esac; return 1; }
  uhttpd_owns_80() { return 1; }                # 拿着 80 的是 nginx
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 2 ] || fail "65: rc=$rc，期望 2（80 不是 uhttpd 在听）"
[ -f "$UHTTPD_BAK" ] || fail '65: 把快照删了'
[ -f "$STATE" ] || fail '65: 把状态文件删了'
[ -f "$CFG" ] || fail '65: 把配置删了'
[ -f "$INIT" ] || fail '65: 把自启脚本删了'
grep -qx disable "$PD/init.log" 2>/dev/null && fail '65: 不该关自启动'
ok '65'

echo "[66] uhttpd 确实接管 80 → 返回 0，正常清理"
PD="$TMP/p66"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  restore_uhttpd() { printf 'listen-80\n' > "$UHTTPD_CFG"; return 0; }
  uhttpd_has_8080() { return 1; }
  initd_uhttpd_restart() { return 0; }
  netstat() { printf 'tcp 0 0 0.0.0.0:80 0.0.0.0:* LISTEN\n'; }
  sleep() { :; }
  uci() { case "$1 $2" in "-q get") printf '0.0.0.0:80\n'; return 0 ;; esac; return 1; }
  uhttpd_owns_80() { return 0; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 0 ] || fail "66: rc=$rc，期望 0（uhttpd 已接管）"
[ ! -f "$STATE" ] || fail '66: 成功路径没删 state'
[ ! -f "$UHTTPD_BAK" ] || fail '66: 成功路径没删快照'
[ ! -f "$CFG" ] || fail '66: 成功路径没删 cfg'
grep -qx disable "$PD/init.log" || fail '66: 成功路径没关自启动'
ok '66'

echo "[67] 重试时 restore_uhttpd 失败、restart 却返回 0 → 返回 2，快照保留"
PD="$TMP/p67"; mkdir -p "$PD"
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  # 第一次就不成功，重试那次也失败
  restore_uhttpd() { return 1; }
  uhttpd_has_8080() { return 1; }
  initd_uhttpd_restart() { return 0; }   # 进程倒是起来了
  netstat() { printf 'tcp 0 0 0.0.0.0:80 0.0.0.0:* LISTEN\n'; }
  sleep() { :; }
  uci() { case "$1 $2" in "-q get") printf '0.0.0.0:80\n'; return 0 ;; esac; return 1; }
  uhttpd_owns_80() { return 0; }
  off ) >/dev/null 2>&1
rc=$?
[ "$rc" = 2 ] || fail "67: rc=$rc，期望 2（配置没恢复成功）"
[ -f "$UHTTPD_BAK" ] || fail '67: 把快照删了'
[ -f "$STATE" ] || fail '67: 把状态文件删了'
grep -qx disable "$PD/init.log" 2>/dev/null && fail '67: 不该关自启动'
ok '67'

echo "[68] mock 护栏：off() 里不能残留 /etc/init.d/uhttpd restart，mock 必须真的接管"
PD="$TMP/p68"; mkdir -p "$PD"
! grep -q '/etc/init.d/uhttpd restart' "$OFF_FN" \
    || fail '68: OFF_FN 里还有真实 init 调用，initd_uhttpd_restart 的 mock 形同虚设'
grep -q 'initd_uhttpd_restart' "$OFF_FN" || fail '68: OFF_FN 里没有 initd_uhttpd_restart'
# 计数器：off() 真的走到 mock 上，计数就必须涨
STATE="$PD/state";     : > "$STATE"
UHTTPD_BAK="$PD/ubak"; : > "$UHTTPD_BAK"
CFG="$PD/cfg";         : > "$CFG"
PID="$PD/pid";         : > "$PID"
INIT="$PD/init"; printf '#!/bin/sh\necho "$1" >> "%s"\n' "$PD/init.log" > "$INIT"; chmod +x "$INIT" 2>/dev/null
UHTTPD_CFG="$PD/uhttpd"; printf 'haproxy-mode\n' > "$UHTTPD_CFG"
( . "$OFF_FN"
  stop_haproxy() { rm -f "$PID"; return 0; }
  restore_uhttpd() { printf 'listen-80\n' > "$UHTTPD_CFG"; return 0; }
  uhttpd_has_8080() { return 1; }
  initd_uhttpd_restart() { echo x >> "$PD/restart.log"; return 0; }
  netstat() { printf 'tcp 0 0 0.0.0.0:80 0.0.0.0:* LISTEN\n'; }
  sleep() { :; }
  uci() { case "$1 $2" in "-q get") printf '0.0.0.0:80\n'; return 0 ;; esac; return 1; }
  uhttpd_owns_80() { return 0; }
  off ) >/dev/null 2>&1
[ -s "$PD/restart.log" ] || fail '68: off() 一次都没调用到 initd_uhttpd_restart'
ok '68'

echo "[69] listen_inodes：只认 LISTEN 的 80，跳过已连接与 8080"
PD="$TMP/p69"; mkdir -p "$PD/net"
printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 00000000:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 11111 1' \
    '   1: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 22222 1' \
    '   2: 00000000:0050 0A000001:9C40 01 00000000:00000000 00:00000000 00000000     0        0 33333 1' \
    '   3: 0B00007F:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 44444 1' \
    > "$PD/net/tcp"
printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 00000000000000000000000000000000:0050 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 55555 1' \
    > "$PD/net/tcp6"
LIFN="$TMP/lifn.fn"
awk '/^listen_inodes\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
    | sed -e 's# /proc/net/tcp6# "$PD/net/tcp6"#g' \
          -e 's# /proc/net/tcp# "$PD/net/tcp"#g' > "$LIFN"
[ -s "$LIFN" ] || fail '69: 抽不出 listen_inodes'
got=$( ( . "$LIFN"; listen_inodes ) | sort | tr '\n' ' ')
[ "$got" = "11111 44444 55555 " ] || fail "69: 解析结果不对：[$got]"
ok '69'

echo "[70] uhttpd_owns_80：靠 fd 指向的 socket inode 认进程，不看端口有没有人听"
PD="$TMP/p70"; mkdir -p "$PD/net" "$PD/proc/1001/fd" "$PD/proc/1002/fd"
printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 00000000:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 77777 1' \
    > "$PD/net/tcp"
: > "$PD/net/tcp6"
ln -s 'socket:[77777]' "$PD/proc/1001/fd/4" 2>/dev/null \
    || skip '70：本平台建不出符号链接（Git Bash noacl），CI 上覆盖'
if [ -L "$PD/proc/1001/fd/4" ]; then
    printf 'nginx\0-g\0daemon off;\0' > "$PD/proc/1001/cmdline"
    ln -s 'socket:[77777]' "$PD/proc/1002/fd/3"
    printf 'uhttpd\0-p\0/var/run/uhttpd.pid\0' > "$PD/proc/1002/cmdline"
    # 这里没有 exe 链接，身份判断会退回 argv[0]，前提是能确认进程还活着。
    printf '1002 (uhttpd) S 1 1 1 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 5555 0 0' > "$PD/proc/1002/stat"
    OWNFN="$TMP/own.fn"
    awk '/^(listen_inodes|inode_hit|pid_start|exe_is_uhttpd|pid_is_uhttpd|uhttpd_owns_80)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
        | sed -e 's# /proc/net/tcp6# "$PD/net/tcp6"#g' \
              -e 's# /proc/net/tcp# "$PD/net/tcp"#g' \
              -e 's#"/proc/#"$PD/proc/#g' \
              -e 's# /proc/# $PD/proc/#g' > "$OWNFN"
    [ -s "$OWNFN" ] || fail '70: 抽不出 uhttpd_owns_80'
    ( . "$OWNFN"; uhttpd_owns_80 ) || fail '70: 没认出持有 80 的 uhttpd'
    # 把 uhttpd 换成一个不相干的进程名，就应当认不出来
    printf 'nginx\0-g\0daemon off;\0' > "$PD/proc/1002/cmdline"
    ( . "$OWNFN"; uhttpd_owns_80 ) && fail '70: 别人拿着 80 也算接管了'
    ok '70'
fi

echo "[71] inode_hit：换行分隔的 inode 列表，开头/中间/末尾都必须命中"
PD="$TMP/p71"; mkdir -p "$PD"
HITFN="$TMP/hit.fn"
awk '/^inode_hit\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" > "$HITFN"
[ -s "$HITFN" ] || fail '71: 抽不出 inode_hit'
ILIST=$(printf '11111\n22222\n33333')
( . "$HITFN"; inode_hit 11111 "$ILIST" ) || fail '71: 开头的 inode 没命中'
( . "$HITFN"; inode_hit 22222 "$ILIST" ) \
    || fail '71: 中间的 inode 没命中（换行没规范化，这正是 B1R12 的 bug）'
( . "$HITFN"; inode_hit 33333 "$ILIST" ) || fail '71: 末尾的 inode 没命中'
( . "$HITFN"; inode_hit 44444 "$ILIST" ) && fail '71: 不在列表里的 inode 被命中'
( . "$HITFN"; inode_hit 1111  "$ILIST" ) && fail '71: 前缀相同的 inode 被误命中'
ok '71'

echo "[72] exe 判定规则（含 deleted）、argv[0] 回退、进程存活校验"
PD="$TMP/p72"; mkdir -p "$PD"
PROCROOT="$PD/proc"; mkdir -p "$PROCROOT"
PIDFN="$TMP/pidu.fn"
awk '/^(pid_start|exe_is_uhttpd|pid_is_uhttpd)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
    | sed -e 's#"/proc/#"$PROCROOT/#g' > "$PIDFN"
[ -s "$PIDFN" ] || fail '72: 抽不出 pid_is_uhttpd 组'

# 72a：exe 规则本身（纯字符串，不依赖符号链接）
( . "$PIDFN"; exe_is_uhttpd /usr/sbin/uhttpd ) || fail '72a: 正常 exe 没认出来'
( . "$PIDFN"; exe_is_uhttpd "/usr/sbin/uhttpd (deleted)" ) \
    || fail '72a: exe 带 (deleted) 被误拒（这会卡住正常卸载）'
( . "$PIDFN"; exe_is_uhttpd /usr/sbin/nginx ) && fail '72a: nginx 被认成 uhttpd'
( . "$PIDFN"; exe_is_uhttpd /usr/sbin/uhttpd-helper ) && fail '72a: 名字带 uhttpd 前缀的被认成 uhttpd'

# 72b：exe 不可读时回退 argv[0]
( sleep 60 >/dev/null 2>&1 & echo $! > "$PD/p.pid" )
P=$(cat "$PD/p.pid"); [ -n "$P" ] || fail '72: 造不出真实进程'
mkdir -p "$PROCROOT/$P"          # 没有 exe 链接 ⇒ 走 cmdline 回退
printf '123 (uhttpd) S 1 1 1 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 98765 0 0' > "$PROCROOT/$P/stat"
printf 'uhttpd\0-f\0/etc/config/uhttpd\0' > "$PROCROOT/$P/cmdline"
( . "$PIDFN"; pid_is_uhttpd "$P" ) || fail '72b: argv[0] 是 uhttpd 却没认出来'
printf '/usr/sbin/uhttpd\0-f\0' > "$PROCROOT/$P/cmdline"
( . "$PIDFN"; pid_is_uhttpd "$P" ) || fail '72b: argv[0] 是绝对路径却没认出来'
printf 'nginx\0-g\0daemon off;\0--tag\0uhttpd\0' > "$PROCROOT/$P/cmdline"
( . "$PIDFN"; pid_is_uhttpd "$P" ) \
    && fail '72b: 只是参数里带 uhttpd，被误认成 uhttpd 本体'

# 72c：exe 不可读且确认不了进程存活 → 必须判失败
rm -f "$PROCROOT/$P/stat"
printf 'uhttpd\0-f\0' > "$PROCROOT/$P/cmdline"
( . "$PIDFN"; pid_is_uhttpd "$P" ) \
    && fail '72c: 拿不到启动时刻（判断不了是否同一进程）却给了肯定结论'

# 72d：两次读之间启动时刻变了（PID 被复用）→ 必须判失败。
# 这个竞态用静态文件造不出来，改成让 pid_start 前后给出不同的值；
# 计数走文件，因为 $( ) 是各自的子 shell，变量在里面加不起来。
( . "$PIDFN"
  pid_start() {
      _c="$PD/cnt"
      _v=$(cat "$_c" 2>/dev/null || echo 0)
      _v=$((_v + 1))
      printf '%s' "$_v" > "$_c"
      if [ "$_v" = 1 ]; then echo 111; else echo 222; fi
  }
  pid_is_uhttpd "$P" ) \
    && fail '72d: 两次读到的启动时刻不同（PID 被复用）仍判成功'
kill -9 "$P" 2>/dev/null || true
ok '72'

echo "[73] 读不到 /proc/net/tcp 、以及读到了但没有 80 → 都算「无法确认」"
PD="$TMP/p73"; mkdir -p "$PD"
OWNFN2="$TMP/own2.fn"
awk '/^(listen_inodes|inode_hit|pid_start|exe_is_uhttpd|pid_is_uhttpd|uhttpd_owns_80)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
    | sed -e 's# /proc/net/tcp6# "$PD/net/tcp6"#g' \
          -e 's# /proc/net/tcp# "$PD/net/tcp"#g' \
          -e 's#"/proc/#"$PD/proc/#g' \
          -e 's# /proc/# $PD/proc/#g' > "$OWNFN2"
[ -s "$OWNFN2" ] || fail '73: 抽不出 uhttpd_owns_80'
# 两个 tcp 文件都不存在 ⇒ 读取失败
OUT1=$( ( . "$OWNFN2"; uhttpd_owns_80 ) 2>&1 ) && fail '73: 读不到 /proc/net/tcp 却当成已确认'
case "$OUT1" in
    *读不到*) ;;
    *) fail "73: 读取失败没被区分出来（输出：$OUT1）" ;;
esac
# 文件存在但没有 80 的 LISTEN ⇒ 确实没监听，同样不能算确认，但原因不同
mkdir -p "$PD/net"
printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 00000000:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 88888 1' \
    > "$PD/net/tcp"
: > "$PD/net/tcp6"
mkdir -p "$PD/proc"
OUT2=$( ( . "$OWNFN2"; uhttpd_owns_80 ) 2>&1 ) && fail '73: 80 上没有监听却当成已确认'
case "$OUT2" in
    *没有任何监听*) ;;
    *) fail "73: 没监听没被区分出来（输出：$OUT2）" ;;
esac
ok '73'

echo "[74] exe 是 nginx、argv[0] 是 uhttpd → 必须拒绝（exe 优先）"
PD="$TMP/p74"; mkdir -p "$PD/net" "$PD/proc/2001"
printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 00000000:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 91001 1' \
    > "$PD/net/tcp"
: > "$PD/net/tcp6"
ln -s "$PD/bin/nginx" "$PD/proc/2001/exe" 2>/dev/null \
    || skip '74：本平台建不出符号链接（需要管理员权限），CI 上覆盖'
if [ -L "$PD/proc/2001/exe" ]; then
    mkdir -p "$PD/proc/2001/fd"
    ln -s 'socket:[91001]' "$PD/proc/2001/fd/4"
    printf 'uhttpd\0-f\0/etc/config/uhttpd\0' > "$PD/proc/2001/cmdline"
    printf '2001 (uhttpd) S 1 1 1 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 4444 0 0' > "$PD/proc/2001/stat"
    OWNFN74="$TMP/own74.fn"
    awk '/^(listen_inodes|inode_hit|pid_start|exe_is_uhttpd|pid_is_uhttpd|uhttpd_owns_80)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
        | sed -e 's# /proc/net/tcp6# "$PD/net/tcp6"#g' \
              -e 's# /proc/net/tcp# "$PD/net/tcp"#g' \
              -e 's#"/proc/#"$PD/proc/#g' \
              -e 's# /proc/# $PD/proc/#g' > "$OWNFN74"
    ( . "$OWNFN74"; uhttpd_owns_80 ) \
        && fail '74: exe 是 nginx，只因命令行写着 uhttpd 就判定接管'
    ok '74'
fi

echo "[75] exe 是 uhttpd（含 deleted）、argv[0] 是 nginx → 必须识别"
PD="$TMP/p75"; mkdir -p "$PD/net" "$PD/proc/2002/fd"
printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 00000000:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 91002 1' \
    > "$PD/net/tcp"
: > "$PD/net/tcp6"
ln -s "$PD/bin/uhttpd" "$PD/proc/2002/exe" 2>/dev/null \
    || skip '75：本平台建不出符号链接（需要管理员权限），CI 上覆盖'
if [ -L "$PD/proc/2002/exe" ]; then
    ln -s 'socket:[91002]' "$PD/proc/2002/fd/4"
    printf 'nginx\0-g\0daemon off;\0' > "$PD/proc/2002/cmdline"
    printf '2002 (uhttpd) S 1 1 1 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 7777 0 0' > "$PD/proc/2002/stat"
    OWNFN75="$TMP/own75.fn"
    awk '/^(listen_inodes|inode_hit|pid_start|exe_is_uhttpd|pid_is_uhttpd|uhttpd_owns_80)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
        | sed -e 's# /proc/net/tcp6# "$PD/net/tcp6"#g' \
              -e 's# /proc/net/tcp# "$PD/net/tcp"#g' \
              -e 's#"/proc/#"$PD/proc/#g' \
              -e 's# /proc/# $PD/proc/#g' > "$OWNFN75"
    ( . "$OWNFN75"; uhttpd_owns_80 ) \
        || fail '75: exe 是 uhttpd 却因为命令行是 nginx 被拒'
    rm -f "$PD/proc/2002/exe"
    ln -s "$PD/bin/uhttpd (deleted)" "$PD/proc/2002/exe" 2>/dev/null
    ( . "$OWNFN75"; uhttpd_owns_80 ) \
        || fail '75: exe 带 (deleted) 被误拒（正常进程被当成陌生人）'
    ok '75'
fi

echo "[76] IPv4 表可读、IPv6 表不可读 → 不能当成完整检查通过"
PD="$TMP/p76"; mkdir -p "$PD/net" "$PD/proc/2003/fd"
# IPv4 侧就是一个货真价实的 uhttpd 在听 80
printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 00000000:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 91003 1' \
    > "$PD/net/tcp"
# tcp6 不存在 ⇒ 读不到
OWNFN76="$TMP/own76.fn"
awk '/^(listen_inodes|inode_hit|pid_start|exe_is_uhttpd|pid_is_uhttpd|uhttpd_owns_80)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
    | sed -e 's# /proc/net/tcp6# "$PD/net/tcp6"#g' \
          -e 's# /proc/net/tcp# "$PD/net/tcp"#g' \
          -e 's#"/proc/#"$PD/proc/#g' \
          -e 's# /proc/# $PD/proc/#g' > "$OWNFN76"
OUT76=$( ( . "$OWNFN76"; uhttpd_owns_80 ) 2>&1 ) \
    && fail '76: IPv6 表读不到，却当成完整的 IPv4+IPv6 检查通过了'
case "$OUT76" in
    *tcp6*|*IPv6*) ;;
    *) fail "76: 没指出 IPv6 侧不完整（输出：$OUT76）" ;;
esac
# 补上 tcp6（空表）后：不能再报读取不完整，必须真正进到 inode 持有者检查。
# 此时没有任何进程持有 91003，所以结论应当是「持有者不是 uhttpd」。
: > "$PD/net/tcp6"
OUT76B=$( ( . "$OWNFN76"; uhttpd_owns_80 ) 2>&1 ) \
    && fail '76: 没有进程持有该 inode，却判成功了'
case "$OUT76B" in
    *tcp6*|*IPv6*) fail "76: 补齐 tcp6 后仍报读取不完整（输出：$OUT76B）" ;;
esac
case "$OUT76B" in
    *"持有 80 的进程不是 uhttpd"*) ;;
    *) fail "76: 没进到 inode 持有者检查（输出：$OUT76B）" ;;
esac
ok '76'

echo "[77] 多个 80 监听 inode，uhttpd 持有第二个 → uhttpd_owns_80 必须成功"
PD="$TMP/p77"; mkdir -p "$PD/net" "$PD/proc/3001/fd" "$PD/proc/3002/fd"
printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 00000000:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 92001 1' \
    '   1: 0100007F:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 92002 1' \
    > "$PD/net/tcp"
: > "$PD/net/tcp6"
# 3001 拿着第一个 inode（nginx），3002 拿着第二个（uhttpd）
ln -s 'socket:[92001]' "$PD/proc/3001/fd/4" 2>/dev/null \
    || skip '77：本平台建不出符号链接（需要管理员权限），CI 上覆盖'
if [ -L "$PD/proc/3001/fd/4" ]; then
    ln -s 'socket:[92002]' "$PD/proc/3002/fd/4"
    printf 'nginx\0-g\0daemon off;\0' > "$PD/proc/3001/cmdline"
    printf 'uhttpd\0-p\0/var/run/uhttpd.pid\0' > "$PD/proc/3002/cmdline"
    printf '3002 (uhttpd) S 1 1 1 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 6666 0 0' > "$PD/proc/3002/stat"
    OWNFN77="$TMP/own77.fn"
    awk '/^(listen_inodes|inode_hit|pid_start|exe_is_uhttpd|pid_is_uhttpd|uhttpd_owns_80)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
        | sed -e 's# /proc/net/tcp6# "$PD/net/tcp6"#g' \
              -e 's# /proc/net/tcp# "$PD/net/tcp"#g' \
              -e 's#"/proc/#"$PD/proc/#g' \
              -e 's# /proc/# $PD/proc/#g' > "$OWNFN77"
    ( . "$OWNFN77"; uhttpd_owns_80 ) \
        || fail '77: uhttpd 持有第二个监听 inode，没认出来（多 inode 匹配又坏了）'
    # 把 uhttpd 换成 nginx，就应当认不出来
    printf 'nginx\0-g\0daemon off;\0' > "$PD/proc/3002/cmdline"
    ( . "$OWNFN77"; uhttpd_owns_80 ) && fail '77: 第二个 inode 换成 nginx 也算接管了'
    ok '77'
fi

echo "[78] FD 扫描期间 PID 被复用（启动时刻变了）→ 不认定接管"
PD="$TMP/p78"; mkdir -p "$PD/net" "$PD/proc/4001/fd"
printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 00000000:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 93001 1' \
    > "$PD/net/tcp"
: > "$PD/net/tcp6"
ln -s "$PD/bin/uhttpd" "$PD/proc/4001/exe" 2>/dev/null \
    || skip '78：本平台建不出符号链接（需要管理员权限），CI 上覆盖'
if [ -L "$PD/proc/4001/exe" ]; then
    ln -s 'socket:[93001]' "$PD/proc/4001/fd/4"
    printf 'uhttpd\0-f\0/etc/config/uhttpd\0' > "$PD/proc/4001/cmdline"
    printf '4001 (uhttpd) S 1 1 1 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 8888 0 0' > "$PD/proc/4001/stat"
    OWNFN78="$TMP/own78.fn"
    awk '/^(listen_inodes|inode_hit|pid_start|exe_is_uhttpd|pid_is_uhttpd|uhttpd_owns_80)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
        | sed -e 's# /proc/net/tcp6# "$PD/net/tcp6"#g' \
              -e 's# /proc/net/tcp# "$PD/net/tcp"#g' \
              -e 's#"/proc/#"$PD/proc/#g' \
              -e 's# /proc/# $PD/proc/#g' > "$OWNFN78"
    [ -s "$OWNFN78" ] || fail '78: 抽不出 uhttpd_owns_80'

    # 对照：启动时刻始终一致 → 必须认出（否则下面的失败可能只是校验写过头）
    rm -f "$PD/cnt"
    ( . "$OWNFN78"
      pid_start() { echo 8888; }
      uhttpd_owns_80 ) || fail '78: 启动时刻一致却没认出来（校验写过头了）'

    # 扫描前后启动时刻不同 → PID 已被复用，不能把旧 inode 和新身份拼在一起
    rm -f "$PD/cnt"
    ( . "$OWNFN78"
      pid_start() {
          _c="$PD/cnt"
          _v=$(cat "$_c" 2>/dev/null || echo 0)
          _v=$((_v + 1))
          printf '%s' "$_v" > "$_c"
          if [ "$_v" = 1 ]; then echo 8888; else echo 9999; fi
      }
      uhttpd_owns_80 ) \
        && fail '78: 扫描期间 PID 被复用，仍认定 uhttpd 接管了 80'
    ok '78'
fi

echo "[79] 表通过了 -r 检查但 awk 读失败 → 不能当成完整结果"
PD="$TMP/p79"; mkdir -p "$PD/net" "$PD/proc"
: > "$PD/net/tcp"
: > "$PD/net/tcp6"
OWNFN79="$TMP/own79.fn"
awk '/^(listen_inodes|inode_hit|pid_start|exe_is_uhttpd|pid_is_uhttpd|uhttpd_owns_80)\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$HP_SRC" \
    | sed -e 's# /proc/net/tcp6# "$PD/net/tcp6"#g' \
          -e 's# /proc/net/tcp# "$PD/net/tcp"#g' \
          -e 's#"/proc/#"$PD/proc/#g' \
          -e 's# /proc/# $PD/proc/#g' > "$OWNFN79"
[ -s "$OWNFN79" ] || fail '79: 抽不出 uhttpd_owns_80'

# 两个文件都存在且 -r 为真，只有 awk 失败 —— 用函数替换造这个状态，
# 免得依赖「某个 awk 实现打开目录会不会报错」这种平台差异。
# 79a：两张表都读失败 → 连 IPv4 基线都没有
OUT79A=$( ( . "$OWNFN79"
  awk() { return 2; }
  uhttpd_owns_80 ) 2>&1 ) \
    && fail '79a: awk 全失败，却判成了完整结果'
case "$OUT79A" in
    *读不到*) ;;
    *) fail "79a: IPv4 读失败没被识别（输出：$OUT79A）" ;;
esac

# 79b：IPv4 读到（给出一个 inode），IPv6 读失败 → 不完整，也要拒
rm -f "$PD/cnt"
OUT79B=$( ( . "$OWNFN79"
  awk() {
      _c="$PD/cnt"
      _v=$(cat "$_c" 2>/dev/null || echo 0)
      _v=$((_v + 1))
      printf '%s' "$_v" > "$_c"
      if [ "$_v" = 1 ]; then printf '95001\n'; return 0; fi
      return 2
  }
  uhttpd_owns_80 ) 2>&1 ) \
    && fail '79b: IPv6 表读失败（IPv4 读到了），却判成了完整结果'
case "$OUT79B" in
    *tcp6*|*IPv6*) ;;
    *) fail "79b: IPv6 读失败没被识别（输出：$OUT79B）" ;;
esac
ok '79'

echo "[80] HAProxy 健康判据：/ 的 401/403 可接受，/ui 与 /version 不合格仍拒绝"
HEALTH_FN="$TMP/health80.fn"
extract "$HP_SRC" health_codes_ok "$HEALTH_FN"
if ( . "$HEALTH_FN"; health_codes_ok 200 200 401 ); then :; else fail '80: 原正常组合 200/200/401 被拒'; fi
if ( . "$HEALTH_FN"; health_codes_ok 302 200 200 ); then :; else fail '80: 原正常组合 302/200/200 被拒'; fi
if ( . "$HEALTH_FN"; health_codes_ok 401 200 401 ); then :; else fail '80: / 返回 401 被误拒'; fi
if ( . "$HEALTH_FN"; health_codes_ok 403 200 401 ); then :; else fail '80: / 返回 403 且 /ui、/version 正常却被拒'; fi
if ( . "$HEALTH_FN"; health_codes_ok 403 200 200 ); then :; else fail '80: / 返回 403 且 /ui、/version 正常却被拒（200 版）'; fi
if ( . "$HEALTH_FN"; health_codes_ok 403 502 401 ); then fail '80: /ui/ 502 仍应拒绝'; fi
if ( . "$HEALTH_FN"; health_codes_ok 403 302 401 ); then fail '80: /ui/ 302 仍应拒绝'; fi
if ( . "$HEALTH_FN"; health_codes_ok 403 200 502 ); then fail '80: /version 502 仍应拒绝'; fi
if ( . "$HEALTH_FN"; health_codes_ok 403 200 302 ); then fail '80: /version 302 仍应拒绝'; fi
if ( . "$HEALTH_FN"; health_codes_ok 404 200 401 ); then fail '80: / 404 仍应拒绝'; fi
if ( . "$HEALTH_FN"; health_codes_ok 500 200 401 ); then fail '80: / 500 仍应拒绝'; fi
if ( . "$HEALTH_FN"; health_codes_ok 000 200 401 ); then fail '80: / 无响应仍应拒绝'; fi
ok '80'

echo "✔ B1R16 tests passed (80 cases)"
