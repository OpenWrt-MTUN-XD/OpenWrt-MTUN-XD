#!/bin/sh
# mihomo-apply revision 乐观锁回归：GET ?rev=1、409、423、写锁清理。
# 用临时 BASE 跑生产脚本副本；不碰 /etc/mihomo，不联网，不需要 root。
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mtun-applyrev.XXXXXX") || exit 1
BASE="$TMP/base"
mkdir -p "$BASE"
CFG="$BASE/config.yaml"
cat > "$CFG" <<'EOF'
mode: rule
secret: testsecret
external-controller: 127.0.0.1:9090
EOF

CSCRIPT="$TMP/mihomo-apply"
sed "s|^BASE='/etc/mihomo'|BASE='$BASE'|" \
    "$ROOT/generator/deploy/mihomo-apply" > "$CSCRIPT" || exit 1
chmod +x "$CSCRIPT"

PASS=0
FAIL=0
LOCK=/tmp/mtun-xd-apply.lock
LOCK_HOLDER=''

cleanup() {
    [ -n "$LOCK_HOLDER" ] && kill "$LOCK_HOLDER" 2>/dev/null
    rm -rf "$LOCK" "$TMP"
}
trap cleanup EXIT INT TERM

ok() { printf '  ✔ %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '  ✘ %s\n' "$1"; FAIL=$((FAIL + 1)); }
body() { printf '%s\n' "$1" | tr -d '\r' | awk 'f { print } /^$/ { f = 1 }'; }

GET_REV=$(REQUEST_METHOD=GET QUERY_STRING='rev=1' HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" 2>&1)
REV=$(body "$GET_REV" | tr -d '\n\r')
case "$GET_REV" in *'Status: 200 OK'*) ok 'GET ?rev=1 返回 200' ;; *) bad 'GET ?rev=1 未返回 200' ;; esac
if printf '%s' "$REV" | grep -Eq '^[0-9a-f]{32,}$'; then ok 'revision 为非空十六进制'; else bad "revision 格式异常：$REV"; fi
case "$GET_REV" in *'Access-Control-Allow-Methods: GET, POST, OPTIONS'*) ok 'CORS 允许 GET' ;; *) bad 'CORS 未允许 GET' ;; esac

NOAUTH=$(REQUEST_METHOD=GET QUERY_STRING='rev=1' HTTP_AUTHORIZATION='' sh "$CSCRIPT" 2>&1)
case "$NOAUTH" in *'Status: 401 Unauthorized'*) ok 'GET ?rev=1 无鉴权返回 401' ;; *) bad 'GET ?rev=1 无鉴权未拒绝' ;; esac

PLAIN=$(REQUEST_METHOD=GET QUERY_STRING='' HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" 2>&1)
case "$PLAIN" in *'Status: 405 Method Not Allowed'*) ok '普通 GET 仍返回 405（兼容探测）' ;; *) bad '普通 GET 未返回 405' ;; esac

# 配置变化后 revision 必须变化
printf 'profile:\n  store-selected: true\n' >> "$CFG"
GET_REV2=$(REQUEST_METHOD=GET QUERY_STRING='rev=1' HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" 2>&1)
REV2=$(body "$GET_REV2" | tr -d '\n\r')
[ -n "$REV2" ] && [ "$REV2" != "$REV" ] && ok '配置变化后 revision 变化' || bad '配置变化后 revision 未变化'

# 旧 revision 写盘：409，配置不变，锁释放
printf 'mode: rule\n' | REQUEST_METHOD=POST QUERY_STRING="rev=$REV" HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" >"$TMP/stale.out" 2>&1
case "$(cat "$TMP/stale.out")" in *'Status: 409 Conflict'*) ok '旧 revision 写盘返回 409' ;; *) bad '旧 revision 未返回 409' ;; esac
grep -q '^profile:' "$CFG" && ok '409 未改写配置' || bad '409 改写了配置'
[ ! -e "$LOCK" ] && ok '409 后写锁已释放' || bad '409 后写锁残留'

# 当前 revision 通过后空 body 应走到 400（证明版本校验已放行，未动配置）
printf '' | REQUEST_METHOD=POST QUERY_STRING="rev=$REV2" HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" >"$TMP/current.out" 2>&1
case "$(cat "$TMP/current.out")" in *'Status: 400 Bad Request'*) ok '当前 revision 通过版本校验' ;; *) bad '当前 revision 未通过版本校验' ;; esac
[ ! -e "$LOCK" ] && ok '当前 revision 失败路径释放写锁' || bad '当前 revision 失败路径写锁残留'

# 持有者路径必须含 mihomo-apply，否则会被按 PID 复用接管（见下一用例）
mkdir -p "$TMP/hold"
printf '#!/bin/sh\nsleep 20\n' > "$TMP/hold/mihomo-apply"
chmod +x "$TMP/hold/mihomo-apply"
"$TMP/hold/mihomo-apply" &
LOCK_HOLDER=$!
mkdir -p "$LOCK"
echo "$LOCK_HOLDER" > "$LOCK/pid"
printf 'mode: rule\n' | REQUEST_METHOD=POST QUERY_STRING="rev=$REV2" HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" >"$TMP/busy.out" 2>&1
case "$(cat "$TMP/busy.out")" in *'Status: 423 Locked'*) ok '写锁占用时返回 423' ;; *) bad '写锁占用时未返回 423' ;; esac
grep -q '^profile:' "$CFG" && ok '423 未改写配置' || bad '423 改写了配置'
rm -rf "$LOCK"
kill "$LOCK_HOLDER" 2>/dev/null
LOCK_HOLDER=''

# 陈旧锁自动接管：不存在的 PID 不应阻塞，最终走到 400
mkdir -p "$LOCK"
echo 999999 > "$LOCK/pid"
printf '' | REQUEST_METHOD=POST QUERY_STRING="rev=$REV2" HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" >"$TMP/stale-lock.out" 2>&1
case "$(cat "$TMP/stale-lock.out")" in *'Status: 400 Bad Request'*) ok '陈旧写锁可自动接管' ;; *) bad '陈旧写锁阻塞了写入' ;; esac
[ ! -e "$LOCK" ] && ok '陈旧锁接管后已释放' || bad '陈旧锁接管后残留'

# PID 复用：锁里的 PID 还活着，但 cmdline 不是本 CGI -> 必须接管，不能永久 423
if [ -r "/proc/$$/cmdline" ]; then
    sleep 20 &
    REUSED=$!
    mkdir -p "$LOCK"
    echo "$REUSED" > "$LOCK/pid"
    printf '' | REQUEST_METHOD=POST QUERY_STRING="rev=$REV2" HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" >"$TMP/reused.out" 2>&1
    case "$(cat "$TMP/reused.out")" in *'Status: 400 Bad Request'*) ok 'PID 复用不阻塞写入' ;; *) bad 'PID 复用导致永久 423' ;; esac
    [ ! -e "$LOCK" ] && ok 'PID 复用接管后锁已释放' || bad 'PID 复用接管后锁残留'
    kill "$REUSED" 2>/dev/null
else
    printf '  - 跳过 PID 复用用例（当前环境无 /proc）\n'
fi

echo ""
if [ "$FAIL" -gt 0 ]; then
    echo "✘ apply revision 回归失败：$FAIL 项（通过 $PASS 项）"
    exit 1
fi
echo "✔ apply revision 回归通过（$PASS 项）"
