#!/bin/sh
# B1R / B1R2 批回归：卸载与升级安全 4 项
#
#   原 10 条（1-10）语义不变，B1R 增 16 条（11-26），B1R2 增 7 条（27-33），
#   B1R3 再增 5 条（34-38：回滚失败可判、strip 失败中止、nginx-only 入口），
#   B1R4 再增 4 条（39-42：uci 读取异常、add_list 失败、权限保留、helper 改后失败），
#   B1R5 再增 2 条（43-44：UCI 暂存事务边界、两处配置同时被改的回滚）：
#     · strip_cron_entry —— 两次 grep 的 0/1/2 分开看（读失败必须报错）；
#       同目录 mktemp 临时文件；写回后权限继承原文件；失败不留残留。
#     · strip_legacy_config_dir —— 目录里**每一项**都必须是旧 kit；出现任何未知
#       文件 / 目录 / 符号链接就整体保留（宁可留一个目录，也不删用户数据）。
#     · relink_cgi —— 核对链接**目标本身**（不是只看 -x）；源缺失时保持现状。
#     · uninstall_all —— expose_purge 失败时恢复服务原状（enable / start），
#       且因为排在所有删除之前，核心与面板都还在。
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
seg=$(sed -n "${p},$((p + 16))p" "$MTUN")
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

echo "[32] expose_off：HAProxy 没退出就停手，不再摘 uhttpd 条目"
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
[ ! -s "$TMP/p32.strip" ] || fail '32: HAProxy 占着 80 还去摘 uhttpd（两头空，面板进不去）'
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

echo "✔ B1R5 tests passed (44 cases)"
