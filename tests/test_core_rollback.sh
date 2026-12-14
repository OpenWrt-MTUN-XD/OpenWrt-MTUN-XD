#!/bin/sh
# 核心升级回滚语义回归：从 package/usr/sbin/mtun-xd 抽出 upgrade_core()，
# 用桩替换网络 / 内核 / procd 依赖，验证六条路径。
#
# 覆盖：
#   1. 新核心起不来 + 回滚体正常     → 只说「已回滚到 X」，.bak 清掉
#   2. 新核心起不来 + 回滚体也起不来 → 明说「回滚后仍未启动」，保留 .bak，给日志与校验指引
#   3. 新核心一次就起来              → 不触发回滚
#   4. 备份写回失败（mv 失败）       → 明说回滚失败、保留 .bak、不动现役文件
#   5. 升级前没有旧核心（无 .bak）    → 明说无旧版本可回滚，不谎称已回滚
#   6. 下载返回成功但文件为空         → 不谎称「已装」，仍走回滚
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SRC="$ROOT/package/usr/sbin/mtun-xd"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mtun-rollback.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT INT TERM

fail() { echo "FAIL: $*" >&2; exit 1; }

awk '/^upgrade_core\(\) \{/ { f = 1 } f { print } f && /^\}$/ { exit }' "$SRC" > "$TMP/fn.raw"
[ -s "$TMP/fn.raw" ] || fail '抽不到 upgrade_core()'
grep -q 'core_alive' "$TMP/fn.raw" || fail 'upgrade_core 里没有 core_alive'

# 绝对路径的 procd 脚本换成桩
sed "s#/etc/init.d/mihomo#$TMP/init.sh#g" "$TMP/fn.raw" > "$TMP/fn.sh"

printf '#!/bin/sh\nexit 0\n' > "$TMP/init.sh"
chmod +x "$TMP/init.sh"

BASE="$TMP/base"
BIN="$BASE/mihomo"
START_STAMP="$TMP/stamp"
LOG="$TMP/log"
mkdir -p "$BASE"

say() { printf '%s\n' "$*"; }
core_version() { echo 1.19.30; }
latest_tag() { echo v1.19.35; }

# 轮询里的 sleep 1 全部抹平：断言只看轮询次数与分支文案，真等 15 秒没有意义
sleep() { :; }

# FETCH：core = 正常写入；empty = 下载「成功」但文件是空的（写盘失败 / 空包）
FETCH='core'
fetch_core() {
    case "$FETCH" in
        empty) : > "$BIN"; return 0 ;;
        *)     printf 'new-core\n' > "$BIN"; return 0 ;;
    esac
}

# mv 失败注入：标记文件存在时，PATH 上的 mv 一律返回 1，其余情况直通真 mv
mkdir -p "$TMP/bin"
MV_REAL=''
for _m in /bin/mv /usr/bin/mv; do
    [ -x "$_m" ] && { MV_REAL=$_m; break; }
done
[ -n "$MV_REAL" ] || fail '找不到可用的 mv'
{
    printf '#!/bin/sh\n'
    printf '[ -e "%s" ] && { echo "mv: simulated failure" >&2; exit 1; }\n' "$TMP/mv_fail"
    printf 'exec "%s" "$@"\n' "$MV_REAL"
} > "$TMP/bin/mv"
chmod +x "$TMP/bin/mv"
PATH="$TMP/bin:$PATH"
export PATH

# ALIVE：never = 回滚前后都活不了；ok = 回滚后能活；first = 新核心一次就起来
ALIVE='ok'
core_alive() {
    _n=$(cat "$TMP/alive_n" 2>/dev/null || echo 0)
    _n=$((_n + 1))
    printf '%s' "$_n" > "$TMP/alive_n"
    case "$ALIVE" in
        never)  return 1 ;;
        ok)     [ "$_n" -ge 16 ] ;;
        first)  return 0 ;;
    esac
}

# run_case <alive> [fresh] [empty] [mv_fail]
#   fresh    升级前没有现役核心（无 .bak 可回滚）
#   empty    fetch_core 返回 0 但文件为空
#   mv_fail  备份写回时 mv 失败
run_case() {
    rm -f "$TMP/alive_n" "$TMP/out" "$TMP/mv_fail" "$BIN.bak"
    FETCH='core'
    case " $* " in *' fresh '*) rm -f "$BIN" ;; *) printf 'old-core\n' > "$BIN" ;; esac
    case " $* " in *' empty '*) FETCH='empty' ;; esac
    case " $* " in *' mv_fail '*) : > "$TMP/mv_fail" ;; esac
    ALIVE=$1
    . "$TMP/fn.sh"
    upgrade_core > "$TMP/out" 2>&1
    echo $? > "$TMP/rc"
    rm -f "$TMP/mv_fail"
}

# 1. 回滚成功
run_case ok
[ "$(cat "$TMP/rc")" = 1 ] || fail 'case1 退出码应为 1'
grep -q '已回滚到 1.19.30' "$TMP/out" || { cat "$TMP/out"; fail 'case1 缺「已回滚到」'; }
grep -q '回滚后仍未启动' "$TMP/out" && fail 'case1 不该报「回滚后仍未启动」'
[ ! -f "$BIN.bak" ] || fail 'case1 成功后 .bak 应被清理'
[ "$(cat "$BIN")" = 'old-core' ] || fail 'case1 二进制没退回旧版'

# 2. 回滚后仍失败
run_case never
[ "$(cat "$TMP/rc")" = 1 ] || fail 'case2 退出码应为 1'
grep -q '回滚后仍未启动' "$TMP/out" || { cat "$TMP/out"; fail 'case2 缺「回滚后仍未启动」'; }
grep -q '备份保留在' "$TMP/out" || fail 'case2 缺备份保留提示'
grep -q '单独校验' "$TMP/out" || fail 'case2 缺校验指引'
[ -f "$BIN.bak" ] || fail 'case2 失败时必须保留 .bak'
[ "$(cat "$BIN.bak")" = 'old-core' ] || fail 'case2 .bak 内容不是旧版'
[ "$(cat "$BIN")" = 'old-core' ] || fail 'case2 二进制没退回旧版'

# 3. 一次就起来，不触发回滚
run_case first
[ "$(cat "$TMP/rc")" = 0 ] || fail 'case3 退出码应为 0'
grep -q '已装1.19.35' "$TMP/out" || { cat "$TMP/out"; fail 'case3 缺安装成功提示'; }
grep -q '回滚' "$TMP/out" && fail 'case3 不该出现回滚'
[ ! -f "$BIN.bak" ] || fail 'case3 成功后 .bak 应被清理'

# 4. 备份写回失败：不得谎称已回滚，不得动现役文件
run_case never '' '' mv_fail
[ "$(cat "$TMP/rc")" = 1 ] || fail 'case4 退出码应为 1'
grep -q '回滚失败：无法写回' "$TMP/out" || { cat "$TMP/out"; fail 'case4 缺「回滚失败：无法写回」'; }
grep -q '备份保留在' "$TMP/out" || fail 'case4 缺备份保留提示'
grep -q '已回滚到' "$TMP/out" && fail 'case4 不该声称已回滚'
[ -f "$BIN.bak" ] || fail 'case4 失败时 .bak 必须保留'
[ "$(cat "$BIN.bak")" = 'old-core' ] || fail 'case4 .bak 内容不是旧版'
[ "$(cat "$BIN")" = 'new-core' ] || fail 'case4 写回失败时现役文件不该被改动'

# 5. 升级前没有旧核心：无 .bak 可回滚，不得声称已回滚
run_case never fresh
[ "$(cat "$TMP/rc")" = 1 ] || fail 'case5 退出码应为 1'
grep -q '无旧版本可回滚' "$TMP/out" || { cat "$TMP/out"; fail 'case5 缺「无旧版本可回滚」'; }
grep -q '已回滚到' "$TMP/out" && fail 'case5 不该声称已回滚'
[ ! -f "$BIN.bak" ] || fail 'case5 不该凭空产生 .bak'

# 6. 下载返回 0 但文件为空：不得报「已装」，仍要回滚到旧版
run_case ok empty
[ "$(cat "$TMP/rc")" = 1 ] || fail 'case6 退出码应为 1'
grep -q '已装1.19.35' "$TMP/out" && { cat "$TMP/out"; fail 'case6 空文件不得报「已装」'; }
grep -q '已回滚到 1.19.30' "$TMP/out" || { cat "$TMP/out"; fail 'case6 缺「已回滚到」'; }
[ "$(cat "$BIN")" = 'old-core' ] || fail 'case6 二进制没退回旧版'
[ ! -f "$BIN.bak" ] || fail 'case6 回滚成功后 .bak 应被清理'

echo "✔ core rollback tests passed (6 cases)"
