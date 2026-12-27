#!/bin/sh
# mihomo-apply WAN 环境探测（GET ?net=1）回归。
# 用临时 BASE + mock ip + 临时 NET_SYS 跑生产脚本副本；不碰 /etc/mihomo，不联网，不需要 root。
set -u

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mtun-applynet.XXXXXX") || exit 1
BASE="$TMP/base"
NET_SYS="$TMP/net"
mkdir -p "$BASE" "$NET_SYS" "$TMP/bin"
CFG="$BASE/config.yaml"
cat > "$CFG" <<'EOF'
mode: rule
secret: testsecret
external-controller: 127.0.0.1:9090
proxies:
  - name: test
EOF

CSCRIPT="$TMP/mihomo-apply"
sed -e "s|^BASE='/etc/mihomo'|BASE='$BASE'|" \
    -e "s|^NET_SYS='/sys/class/net'|NET_SYS='$NET_SYS'|" \
    "$ROOT/generator/deploy/mihomo-apply" > "$CSCRIPT" || exit 1
chmod +x "$CSCRIPT"

cat > "$TMP/bin/ip" <<'EOF'
#!/bin/sh
case "$1 $2" in
  '-4 route')
    [ "${MOCK_IP4_FAIL:-0}" = 1 ] && exit 1
    cat "$MOCK_ROUTES4" ;;
  '-6 route')
    [ "${MOCK_IP6_FAIL:-0}" = 1 ] && exit 1
    cat "$MOCK_ROUTES6" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/ip"
: > "$TMP/r4"
: > "$TMP/r6"

PASS=0
FAIL=0
trap 'rm -rf "$TMP"' EXIT INT TERM
ok() { printf '  ✔ %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '  ✘ %s\n' "$1"; FAIL=$((FAIL + 1)); }

AUTH='Bearer testsecret'
netout() {
    REQUEST_METHOD=GET QUERY_STRING='net=1' HTTP_AUTHORIZATION="$AUTH" \
        MOCK_ROUTES4="$TMP/r4" MOCK_ROUTES6="$TMP/r6" PATH="$TMP/bin:$PATH" \
        sh "$CSCRIPT" 2>&1
}

routes() { # dev4 dev6(optional, empty = no IPv6 default route)
    printf 'default via 1.2.3.4 dev %s proto static\n' "$1" > "$TMP/r4"
    if [ -n "${2:-}" ]; then
        printf 'default from 2001:db8::/64 via fe80::1 dev %s proto static metric 512\n' "$2" > "$TMP/r6"
    else
        : > "$TMP/r6"
    fi
}
reset_net() { rm -rf "$NET_SYS"; mkdir -p "$NET_SYS"; }
mtu() { mkdir -p "$NET_SYS/$1"; printf '%s\n' "$2" > "$NET_SYS/$1/mtu"; }
expect_json() { # desc expected-json-substring
    out=$(netout)
    if printf '%s' "$out" | grep -q '^Status: 200 OK' \
       && printf '%s' "$out" | grep -Fq "$2"; then
        ok "$1"
    else
        bad "$1（得到：$(printf '%s' "$out" | tr '\r\n' ' ' | cut -c1-200)）"
    fi
}

# 1) v4/v6 共用 pppoe-wan，MTU 1492
reset_net; routes pppoe-wan pppoe-wan; mtu pppoe-wan 1492
expect_json '默认路由设备 1492 → wan_mtu=1492，有 IPv6' '{"wan_mtu":1492,"wan_ipv6":true}'

# 2) 以太网 1500
reset_net; routes eth0 eth0; mtu eth0 1500
expect_json '默认路由设备 1500 → wan_mtu=1500（1500 合法）' '{"wan_mtu":1500,"wan_ipv6":true}'

# 3) v4 1500 / v6 1492 → 取最小值 1492
reset_net; routes eth0 pppoe-wan; mtu eth0 1500; mtu pppoe-wan 1492
expect_json 'v4/v6 默认路由设备取 MTU 最小值 → 1492' '{"wan_mtu":1492,"wan_ipv6":true}'

# 4) 没有 IPv6 默认路由
reset_net; routes pppoe-wan ''; mtu pppoe-wan 1492
expect_json '无 IPv6 默认路由 → wan_ipv6=false' '"wan_ipv6":false'

# 5) 低 MTU 仍在合法范围内
reset_net; routes pppoe-wan ''; mtu pppoe-wan 1300
expect_json '1300 在 1280–1500 内，保留原值' '{"wan_mtu":1300,"wan_ipv6":false}'

# 6) 先取两族默认路由设备 MTU 的最小值，再校验 1280–1500
reset_net; routes eth0 pppoe-wan; mtu eth0 1600; mtu pppoe-wan 1492
expect_json '1600 与 1492 取最小值 1492（在范围内）' '{"wan_mtu":1492,"wan_ipv6":true}'
reset_net; routes eth0 pppoe-wan; mtu eth0 1200; mtu pppoe-wan 1492
expect_json '最小值 1200 低于 1280 → wan_mtu=null，IPv6 仍可知' '{"wan_mtu":null,"wan_ipv6":true}'
reset_net; routes pppoe-wan ''; mtu pppoe-wan 1600
expect_json '唯一设备 1600 超出范围 → wan_mtu=null' '{"wan_mtu":null,"wan_ipv6":false}'
reset_net; routes pppoe-wan ''; mtu pppoe-wan 1200
expect_json '1200 低于 1280 → wan_mtu=null' '{"wan_mtu":null,"wan_ipv6":false}'

# 7) 设备 MTU 读不到 → wan_mtu=null
reset_net; routes pppoe-wan ''
expect_json '默认路由设备没有 mtu 文件 → wan_mtu=null' '{"wan_mtu":null,"wan_ipv6":false}'

# 8) 没有默认路由 → wan_mtu=null、无 IPv6
reset_net; : > "$TMP/r4"; : > "$TMP/r6"
expect_json '没有默认路由 → 两者都不猜' '{"wan_mtu":null,"wan_ipv6":false}'

# 9) IPv6 路由命令失败 → wan_ipv6=null，MTU 也保守未知
reset_net; routes pppoe-wan pppoe-wan; mtu pppoe-wan 1492
export MOCK_IP6_FAIL=1
expect_json 'ip -6 route 失败 → wan_mtu/wan_ipv6 都是 null' '{"wan_mtu":null,"wan_ipv6":null}'
unset MOCK_IP6_FAIL

# 10) 鉴权与响应头
out=$(netout)
if printf '%s' "$out" | grep -q '^Cache-Control: no-store' \
   && printf '%s' "$out" | grep -qi '^Content-Type: application/json'; then
    ok 'net=1 响应带 no-store 与 application/json'
else
    bad 'net=1 响应缺少 no-store 或 application/json'
fi

AUTH=''
out=$(netout)
case "$out" in *'Status: 401 Unauthorized'*) ok 'net=1 无 Bearer 返回 401' ;; *) bad 'net=1 无 Bearer 未拒绝' ;; esac
AUTH='Bearer wrongsecret'
out=$(netout)
case "$out" in *'Status: 403 Forbidden'*) ok 'net=1 错 secret 返回 403' ;; *) bad 'net=1 错 secret 未拒绝' ;; esac
AUTH='Bearer testsecret'
out=$(REQUEST_METHOD=GET QUERY_STRING='' HTTP_AUTHORIZATION='Bearer testsecret' \
    MOCK_ROUTES4="$TMP/r4" MOCK_ROUTES6="$TMP/r6" PATH="$TMP/bin:$PATH" sh "$CSCRIPT" 2>&1)
case "$out" in *'Status: 405 Method Not Allowed'*) ok '普通 GET 仍返回 405（兼容探测）' ;; *) bad '普通 GET 未返回 405' ;; esac

echo ""
if [ "$FAIL" -gt 0 ]; then
    echo "✘ apply net 回归失败：$FAIL 项（通过 $PASS 项）"
    exit 1
fi
echo "✔ apply net 回归通过（$PASS 项）"
