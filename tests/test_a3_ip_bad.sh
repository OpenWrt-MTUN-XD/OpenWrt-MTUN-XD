#!/bin/sh
# A3-1：地址字面量判定回归。表驱动，覆盖等价写法，不靠前缀匹配。
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SRC="$ROOT/generator/deploy/mihomo-sub"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mtun-a3.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT INT TERM

fail() { echo "FAIL: $*" >&2; exit 1; }

awk '/^ip6_bad\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" > "$TMP/fn.sh"
awk '/^ip_bad\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" >> "$TMP/fn.sh"
awk '/^ssrf_host_bad\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" >> "$TMP/fn.sh"
[ -s "$TMP/fn.sh" ] || fail '抽不到 ip_bad()'
grep -q 'ip6_bad' "$TMP/fn.sh" || fail 'ip_bad 没有走 ip6_bad'
. "$TMP/fn.sh"

n=0
chk() {
    n=$((n + 1))
    if ip_bad "$1"; then got=拒; else got=放; fi
    [ "$got" = "$2" ] || fail "ip_bad $1 期望 $2 实际 $got"
}
chkq() {
    n=$((n + 1))
    if ssrf_host_bad "$1"; then got=拒; else got=放; fi
    [ "$got" = "$2" ] || fail "ssrf_host_bad $1 期望 $2 实际 $got"
}

# IPv4 段
chk 0.0.0.0 拒;      chk 0.1.2.3 拒
chk 10.1.1.1 拒;     chk 100.64.0.1 拒
chk 127.0.0.1 拒;    chk 127.1 拒
chk 169.254.169.254 拒
chk 172.16.0.1 拒;   chk 172.32.0.1 放
chk 192.0.0.1 拒;    chk 192.0.2.1 拒
chk 192.88.99.1 拒;  chk 192.168.1.1 拒
chk 198.18.0.1 拒;   chk 198.19.255.255 拒
chk 198.51.100.1 拒; chk 203.0.113.1 拒
chk 224.0.0.1 拒;    chk 240.0.0.1 拒
chk 255.255.255.255 拒
chk 8.8.8.8 放;      chk 1.1.1.1 放;  chk 1.2.3.4 放

# 非标准写法
chk 2130706433 拒;   chk 167772161 拒;  chk 0177.0.0.1 拒
chkq 0x7f000001 拒;  chkq 0x7f.0.0.1 拒

# IPv6：等价写法必须同判
chk :: 拒
chk ::1 拒
chk 0:0:0:0:0:0:0:0 拒
chk 0:0:0:0:0:0:0:1 拒
chk ::ffff:127.0.0.1 拒
chk ::ffff:7f00:1 拒
chk 0:0:0:0:0:ffff:127.0.0.1 拒
chk 0:0:0:0:0:ffff:7f00:1 拒
chk ::127.0.0.1 拒
chk ::7f00:1 拒
chk 0:0:0:0:0:0:7f00:1 拒
chk ::ffff:192.168.1.1 拒
chk ::ffff:c0a8:101 拒
chk ::ffff:0:127.0.0.1 拒
chk ::ffff:0:8.8.8.8 拒
chk 0:0:0:0:ffff:0:7f00:1 拒
chk fe80::1 拒;      chk fd00::1 拒;     chk fc00::1 拒
chk 64:ff9b::7f00:1 拒
chk 64:ff9b::1.2.3.4 拒
chk 2000::1 放
chk 1fff::1 拒
chk 4000::1 拒

# 2000::/3 内的特殊用途段
chk 2001::1 拒
chk 2001:2::1 拒
chk 2001:10::1 拒
chk 2001:db8::1 拒
chk 2001:0db8::1 拒
chk 2002::1 拒
chk 2002:7f00:1::1 拒
chk 3fff::1 拒
chk 3fff:fff::1 拒
chk 3fff:1000::1 放

# 全球单播正常地址
chk 2001:4860:4860::8888 放
chk 2001:4860:4860:0:0:0:0:8888 放
chk 2001:4860:4860:0:0:0:0:88 放
chk 2606:4700::1111 放
chk 2400:3200::1 放

# 严格语法：非法写法一律拒
chk 2001:::1 拒
chk 2001:00000::1 拒
chk 2001:zzzz::1 拒
chk 2001::1::2 拒
chk 2606:4700::1::2 拒
chk 2001:db8:1:2:3:4:5::6 拒
chk 2001:4860:4860:0:0:0:0:0:8888 拒
chk :2001:4860::1 拒
chk 2001:4860:4860::8888: 拒
chk ::1.2.3.4 拒
chk 2001:db8::1.2.3.4 拒
chk 1.2.3.4:: 拒

# 分组长度、内嵌 IPv4 细节、压缩位数（补守卫断言）
chk 2001:4860::00000:1 拒
chk 2001:4860::01.2.3.4 拒
chk 2001:4860::1.2.3.256 拒
chk 2001:4860::1.2.3 拒
chk 2001:4860:1:2:3:4:5::6 拒

# 方括号：要么不带，要么成对
chk "[2001:4860::8888]" 放
chk "[2001:4860::8888" 拒
chk "2001:4860::8888]" 拒
chk "[::1]" 拒
chk "[[::1]]" 拒

# 主机名与域名
chkq localhost 拒
chkq foo.local 拒
chkq 127.0.0.1.nip.io 放
chkq sub.127.0.0.1.nip.io 放
chkq example.com 放

echo "✔ A3-1 address tests passed ($n cases)"
