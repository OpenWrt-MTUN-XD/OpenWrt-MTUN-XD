#!/bin/sh
# A4：core_alive() 真实 /proc 回归。不替换函数、不伪造 /proc —— 起真进程，读真 /proc/<pid>。
#
# core_alive() 只认两件事：exe 指向现役内核二进制，命令行带 -d <BASE> 或 -f <CFG>；
# 命令行里出现 " -t " 的校验进程必须排除（mihomo -t 的 exe/cmdline 同样满足前两条）。
# 打桩只能证明桩的行为，因此本套件全部用真实进程。
#
# 覆盖：
#   1. exe 命中 + 命令行 -d BASE     → 判活
#   2. exe 命中 + 命令行 -f CFG      → 判活
#   3. exe 命中、命令行同时带 -t 与 -d BASE → 判不活（-t 校验进程）
#   4. 同名 mihomo 但 exe 在别的路径  → 判不活
#   5. exe 命中但命令行没有 -d / -f  → 判不活
#   6. 完全没有进程                   → 判不活
#   7. 进程在跑但二进制已被删除       → 仍判活（升级覆盖场景）
#
# 平台：需要 Linux 的 /proc/<pid>/exe 与 pgrep。其它环境打印 SKIP 并以 0 退出，不计 PASS。
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SRC="$ROOT/package/usr/sbin/mtun-xd"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mtun-alive.XXXXXX") || exit 1
PIDS=''

cleanup() {
    for _p in $PIDS; do kill "$_p" 2>/dev/null; done
    rm -rf "$TMP"
}
trap cleanup EXIT INT TERM

fail() { echo "FAIL: $*" >&2; exit 1; }
skip() { echo "SKIP: $*"; exit 0; }

[ -d /proc/self ] && [ -r /proc/self/exe ] || skip '需要 Linux /proc'
command -v pgrep >/dev/null 2>&1 || skip '需要 pgrep'

BASE="$TMP/base"
BIN="$BASE/mihomo"
CFG="$BASE/config.yaml"
OTHER="$TMP/other"
mkdir -p "$BASE" "$OTHER"

# 内核替身：任意可执行文件都行，这里用系统 sh（exe 就是该路径本身）
cp /bin/sh "$BIN" || fail '无法准备内核替身'
chmod +x "$BIN"
: > "$CFG"
BIN_REAL=$(readlink -f "$BIN" 2>/dev/null || true)
[ -n "$BIN_REAL" ] || fail '取不到 BIN_REAL'

awk '/^core_alive\(\) \{/ { f = 1 } f { print } f && /^\}$/ { exit }' "$SRC" > "$TMP/fn.sh"
[ -s "$TMP/fn.sh" ] || fail '抽不到 core_alive()'
grep -q 'BIN_REAL' "$TMP/fn.sh" || fail 'core_alive 里没有 BIN_REAL 判定'
grep -q '" -t "' "$TMP/fn.sh" || fail 'core_alive 里没有 -t 排除'

alive() { ( . "$TMP/fn.sh"; core_alive ); }

# spawn <可执行文件> [参数...]：起长命进程并等 /proc 就绪，回显 pid。
# 末尾的 `: ` 让 sh 不把最后一条命令优化成 exec，否则 exe 会变成 sleep。
spawn() {
    _b=$1
    shift
    "$_b" -c 'sleep 10; :' "$@" >/dev/null 2>&1 &
    _p=$!
    PIDS="$PIDS $_p"
    _i=0
    while [ ! -e "/proc/$_p/exe" ] && [ "$_i" -lt 50 ]; do
        _i=$((_i + 1))
        sleep 0.1
    done
    printf '%s' "$_p"
}

kill_pid() {
    kill "$1" 2>/dev/null
    wait "$1" 2>/dev/null || true
}

# 1. exe 命中 + -d BASE
p=$(spawn "$BIN" -d "$BASE")
alive || fail 'case1 exe 与 -d 都命中却判不活'
kill_pid "$p"

# 2. exe 命中 + -f CFG
p=$(spawn "$BIN" -f "$CFG")
alive || fail 'case2 命令行用 -f 时判不活'
kill_pid "$p"

# 3. -t 校验进程（同时带 -d BASE，否则排除分支根本没被走到）
p=$(spawn "$BIN" -t -d "$BASE")
alive && fail 'case3 带 -t 的校验进程被当成活内核'
kill_pid "$p"

# 4. 同名进程、exe 在别的路径
cp /bin/sh "$OTHER/mihomo"
chmod +x "$OTHER/mihomo"
p=$(spawn "$OTHER/mihomo" -d "$BASE")
alive && fail 'case4 别的路径的同名进程被当成活内核'
kill_pid "$p"

# 5. exe 命中但命令行没有 -d / -f
p=$(spawn "$BIN" -x "$BASE")
alive && fail 'case5 命令行缺 -d / -f 仍判活'
kill_pid "$p"

# 6. 完全没有进程
alive && fail 'case6 没有内核进程却判活'

# 7. 进程在跑但二进制已被删除（升级覆盖场景）
p=$(spawn "$BIN" -d "$BASE")
rm -f "$BIN"
alive || fail 'case7 二进制被删除后应仍判活（exe 显示 deleted）'
kill_pid "$p"

echo "✔ core_alive /proc tests passed (7 cases)"