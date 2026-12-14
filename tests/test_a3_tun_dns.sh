#!/bin/sh
# A3-2：tun 分支旁路 DNS 预检回归。函数级，用 shell 函数替身接管 curl / nslookup。
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SRC="$ROOT/generator/deploy/mihomo-sub"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mtun-a3t.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT INT TERM
fail() { echo "FAIL: $*" >&2; exit 1; }

awk '/^ip6_bad\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" > "$TMP/fn.sh"
awk '/^ip_bad\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" >> "$TMP/fn.sh"
awk '/^resolve_host_all\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" >> "$TMP/fn.sh"
awk '/^resolve_host\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" >> "$TMP/fn.sh"
awk '/^dns_ip_bad\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" >> "$TMP/fn.sh"
awk '/^tun_target_bad\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" >> "$TMP/fn.sh"
awk '/^url_parse\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" >> "$TMP/fn.sh"
awk '/^ssrf_host_bad\(\) \{/{f=1} f{print} f&&/^\}$/{f=0}' "$SRC" >> "$TMP/fn.sh"
[ -s "$TMP/fn.sh" ] || fail '抽不到函数'
grep -q '^tun_target_bad' "$TMP/fn.sh" || fail 'tun_target_bad 未定义'
grep -q '^resolve_host' "$TMP/fn.sh" || fail 'resolve_host 未定义'
grep -q '^resolve_host_all' "$TMP/fn.sh" || fail 'resolve_host_all 未定义'
grep -q '^url_parse' "$TMP/fn.sh" || fail 'url_parse 未定义'
grep -q '^ssrf_host_bad' "$TMP/fn.sh" || fail 'ssrf_host_bad 未定义'

# 替身必须在被测函数执行前定义；函数优先于 PATH，跨 dash/bash 行为一致。
CURL_LOG="$TMP/curl.log"
NS_LOG="$TMP/ns.log"
: > "$CURL_LOG"
: > "$NS_LOG"
DOH_JSON=''
DOH_JSON6=''
DOH2_IP=''
curl() {
    printf '%s\n' "$*" >> "$CURL_LOG"
    case "$*" in
        *"type=AAAA"*) [ -n "$DOH_JSON6" ] && printf '%s' "$DOH_JSON6" ;;
        *"type=A"*)    [ -n "$DOH_JSON" ] && printf '%s' "$DOH_JSON" ;;
        *"/d?dn="*)    [ -n "$DOH2_IP" ] && printf '%s' "$DOH2_IP" ;;
    esac
    return 0
}
nslookup() { printf '%s\n' "$*" >> "$NS_LOG"; return 0; }

. "$TMP/fn.sh"

doh() {
    DOH_JSON6=''
    [ -n "$1" ] || { DOH_JSON=''; return 0; }
    DOH_JSON="{\"Status\":0,\"Answer\":[{\"name\":\"x\",\"type\":1,\"TTL\":60,\"data\":\"$1\"}]}"
}
dohp() {
    [ -n "$1" ] && DOH_JSON="{\"Status\":0,\"Answer\":[{\"name\":\"x\",\"type\":1,\"TTL\":60,\"data\":\"$1\"}]}" || DOH_JSON=''
    [ -n "$2" ] && DOH_JSON6="{\"Status\":0,\"Answer\":[{\"name\":\"x\",\"type\":28,\"TTL\":60,\"data\":\"$2\"}]}" || DOH_JSON6=''
}

n=0
bad() {
    n=$((n + 1))
    : > "$CURL_LOG"
    : > "$NS_LOG"
    if tun_target_bad "$1"; then got=拒; else got=放; fi
    [ "$got" = "$2" ] || fail "tun_target_bad $1 期望 $2 实际 $got"
}

WAN='eth0'
MIHOMO_SUB_DNS_DISABLED=0

# 公网放行
doh 93.184.216.34;  bad ok.example 放
doh 8.8.8.8;        bad dns.example 放
doh 1.1.1.1;        bad one.example 放

# 内网 / 本机 / 保留段拒绝
doh 192.168.1.10;   bad lan.example 拒
doh 10.1.2.3;       bad ten.example 拒
doh 127.0.0.1;      bad lo.example 拒
doh 169.254.169.254; bad meta.example 拒
doh 100.64.5.5;     bad cgn.example 拒
doh 172.20.0.1;     bad pri.example 拒
doh 198.18.0.9;     bad fakeip.example 拒

# 解析失败：不阻断
doh '';             bad nx.example 放
n=$((n + 1))
[ -s "$NS_LOG" ] && fail '解析失败时不得退回 nslookup'
MIHOMO_SUB_DNS_DISABLED=1
doh 192.168.1.10;   bad off.example 放
MIHOMO_SUB_DNS_DISABLED=0

# 没有可用 WAN：不查、不阻断
WAN=''
doh 192.168.1.10
: > "$CURL_LOG"
n=$((n + 1))
if tun_target_bad lan.example; then got=拒; else got=放; fi
[ "$got" = 放 ] || fail "WAN 为空时应放行，实际 $got"
[ -s "$CURL_LOG" ] && fail 'WAN 为空时不应发起 DoH'
WAN='eth0'

# 预检超时必须是 3 秒，且不启用 nslookup 兜底
doh 93.184.216.34
: > "$CURL_LOG"
: > "$NS_LOG"
tun_target_bad ok.example >/dev/null
grep -q -- '-m 3 ' "$CURL_LOG" || fail 'tun 预检未使用 3 秒超时'
n=$((n + 1))
grep -q -- '--interface eth0' "$CURL_LOG" || fail 'tun 预检未绑定 WAN'
n=$((n + 1))
[ -s "$NS_LOG" ] && fail 'tun 预检不应触发 nslookup 兜底'
n=$((n + 1))
grep -q 'd?dn=' "$CURL_LOG" && fail 'tun 预检不应走明文 DNS 兜底'
n=$((n + 1))

# 直连跳的默认超时仍是 8 秒，兜底仍可用
: > "$CURL_LOG"
resolve_host ok.example >/dev/null
grep -q -- '-m 8 ' "$CURL_LOG" || fail '直连默认超时被改动'
n=$((n + 1))

# 返回码契约：0 = 拒，1 = 放
doh 192.168.1.10
tun_target_bad lan.example; rc=$?
n=$((n + 1))
[ "$rc" = 0 ] || fail "内网应返回 0，实际 $rc"
doh 93.184.216.34
tun_target_bad ok.example; rc=$?
n=$((n + 1))
[ "$rc" = 1 ] || fail "公网应返回 1，实际 $rc"


# IP 字面量：不进 DNS，直接判
lit() {
    n=$((n + 1))
    : > "$CURL_LOG"
    if tun_target_bad "$1"; then got=拒; else got=放; fi
    [ "$got" = "$2" ] || fail "字面量 $1 期望 $2 实际 $got"
    [ -s "$CURL_LOG" ] && fail "字面量 $1 不应发起 DNS"
}
WAN='eth0'
lit 127.0.0.1 拒
lit 192.168.1.1 拒
lit 10.0.0.1 拒
lit 8.8.8.8 放
lit '[::1]' 拒
lit '[fe80::1]' 拒
lit '[fd00::1]' 拒
lit '[2001:4860::8888]' 放

# 多 A 记录：任一内网即拒
doh2() {
    DOH_JSON="{\"Status\":0,\"Answer\":[{\"name\":\"x\",\"type\":1,\"TTL\":60,\"data\":\"$1\"},{\"name\":\"x\",\"type\":1,\"TTL\":60,\"data\":\"$2\"}]}"
}
doh2 93.184.216.34 192.168.1.10; bad mixed1.example 拒
doh2 192.168.1.10 93.184.216.34; bad mixed2.example 拒
doh2 93.184.216.34 10.0.0.5;     bad mixed3.example 拒
doh2 93.184.216.34 8.8.8.8;      bad mixed4.example 放

# DoH 失败时不得退回明文 DNS
doh ''
: > "$CURL_LOG"
tun_target_bad nx2.example >/dev/null
n=$((n + 1))
grep -q 'd?dn=' "$CURL_LOG" && fail 'DoH 失败时不得请求明文 DNS'

# url_parse：IPv6 主机名必须取整段
up() {
    n=$((n + 1))
    url_parse "$1" || fail "url_parse $1 失败"
    [ "$U_HOST" = "$2" ] || fail "url_parse $1 HOST 期望 $2 实际 $U_HOST"
}
up 'http://[fe80::1]/' fe80::1
up 'http://[::1]/' ::1
up 'http://[::ffff:127.0.0.1]/' ::ffff:127.0.0.1
up 'http://[2001:4860::8888]:8080/x' 2001:4860::8888
up 'http://example.com/a' example.com

n=$((n + 1))
url_parse 'http://[2001:4860::8888]:8080/x' >/dev/null
[ "$U_PORT" = 8080 ] || fail "IPv6 带端口解析错误：$U_PORT"

# 主机级与地址级判定必须一致
sb() {
    n=$((n + 1))
    if ssrf_host_bad "$1"; then got=拒; else got=放; fi
    [ "$got" = "$2" ] || fail "ssrf_host_bad $1 期望 $2 实际 $got"
}
sb fe80::1 拒
sb ::1 拒
sb fd00::1 拒
sb 2001:4860::8888 放


# 非规范 IPv4 写法：不进 DNS，直接判
lit 2130706433 拒
lit 127.1 拒
lit 127.0.1 拒
lit 167772161 拒
lit 0x7f.0.0.1 拒
lit 0x7f000001 拒
lit 8.8.4.4 放

# 含数字的合法域名：必须走 DNS 预检，不能被当成字面量拒
dom() {
    n=$((n + 1))
    : > "$CURL_LOG"
    if tun_target_bad "$1"; then got=拒; else got=放; fi
    [ "$got" = "$2" ] || fail "域名 $1 期望 $2 实际 $got"
    grep -q 'type=A$' "$CURL_LOG" || fail "域名 $1 未发起 A 查询"
    grep -q 'type=AAAA$' "$CURL_LOG" || fail "域名 $1 未发起 AAAA 查询"
}
dohp 93.184.216.34 2606:4700::1111
dom v2ray.example.com 放
dom 123.example.com 放
dom node01.example.com 放
dom example123.com 放
dohp 192.168.1.10 2606:4700::1111
dom node02.example.com 拒
DOH_JSON6=''

# 双栈：A 与 AAAA 都必须检查
dohp 93.184.216.34 fd00::1;         bad dual1.example 拒
dohp '' fd00::1;                    bad dual2.example 拒
dohp '' ::1;                        bad dual3.example 拒
dohp '' fe80::1;                    bad dual4.example 拒
dohp 93.184.216.34 2606:4700::1111; bad dual5.example 放
dohp 93.184.216.34 '';              bad dual6.example 放

# Answer 混入 CNAME 不影响提取
DOH_JSON6=''
DOH_JSON="{\"Status\":0,\"Answer\":[{\"name\":\"x\",\"type\":5,\"TTL\":60,\"data\":\"alias.example.\"},{\"name\":\"x\",\"type\":1,\"TTL\":60,\"data\":\"93.184.216.34\"}]}"
bad cname1.example 放
DOH_JSON="{\"Status\":0,\"Answer\":[{\"name\":\"x\",\"type\":5,\"TTL\":60,\"data\":\"alias.example.\"},{\"name\":\"x\",\"type\":1,\"TTL\":60,\"data\":\"192.168.1.5\"}]}"
bad cname2.example 拒

echo "✔ A3-2 tun DNS 预检通过 ($n cases)"
