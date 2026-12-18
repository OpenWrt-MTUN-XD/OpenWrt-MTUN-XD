#!/bin/sh
# mihomo-apply 配置导出（GET ?dump=1）回归。
# 用临时 BASE 跑生产脚本副本；不碰 /etc/mihomo，不联网，不需要 root。
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mtun-applydump.XXXXXX") || exit 1
BASE="$TMP/base"
mkdir -p "$BASE"
CFG="$BASE/config.yaml"
cat > "$CFG" <<'EOF'
mode: rule
secret: testsecret
external-controller: 127.0.0.1:9090
proxies:
  - name: test
EOF

CSCRIPT="$TMP/mihomo-apply"
sed "s|^BASE='/etc/mihomo'|BASE='$BASE'|" \
    "$ROOT/generator/deploy/mihomo-apply" > "$CSCRIPT" || exit 1
chmod +x "$CSCRIPT"

PASS=0
FAIL=0
trap 'rm -rf "$TMP"' EXIT INT TERM

ok() { printf '  ✔ %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '  ✘ %s\n' "$1"; FAIL=$((FAIL + 1)); }

REQUEST_METHOD=GET QUERY_STRING='dump=1' HTTP_AUTHORIZATION='Bearer testsecret' \
    sh "$CSCRIPT" >"$TMP/dump.out" 2>&1
if grep -q '^Status: 200 OK' "$TMP/dump.out" \
   && grep -q '^Cache-Control: no-store' "$TMP/dump.out"; then
    ok 'dump 返回 200 且禁止缓存'
else
    bad 'dump 未返回 200 或缺少 Cache-Control: no-store'
fi

tr -d '\r' < "$TMP/dump.out" | awk 'BEGIN { h = 1 } h && /^$/ { h = 0; next } !h { print }' > "$TMP/dump.body"
if cmp -s "$CFG" "$TMP/dump.body"; then
    ok 'dump 正文与 config.yaml 逐字节相同'
else
    bad 'dump 正文与 config.yaml 不一致'
fi

NOAUTH=$(REQUEST_METHOD=GET QUERY_STRING='dump=1' HTTP_AUTHORIZATION='' sh "$CSCRIPT" 2>&1)
case "$NOAUTH" in *'Status: 401 Unauthorized'*) ok 'dump 无 Bearer 返回 401' ;; *) bad 'dump 无 Bearer 未拒绝' ;; esac

PLAIN=$(REQUEST_METHOD=GET QUERY_STRING='' HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" 2>&1)
case "$PLAIN" in *'Status: 405 Method Not Allowed'*) ok '普通 GET 仍返回 405' ;; *) bad '普通 GET 未返回 405' ;; esac

rm -f "$CFG"
MISSING=$(REQUEST_METHOD=GET QUERY_STRING='dump=1' HTTP_AUTHORIZATION='Bearer testsecret' sh "$CSCRIPT" 2>&1)
case "$MISSING" in *'Status: 404 Not Found'*) ok '没有 config.yaml 时返回 404' ;; *) bad '没有 config.yaml 时未返回 404' ;; esac

echo ""
if [ "$FAIL" -gt 0 ]; then
    echo "✘ apply dump 回归失败：$FAIL 项（通过 $PASS 项）"
    exit 1
fi
echo "✔ apply dump 回归通过（$PASS 项）"
