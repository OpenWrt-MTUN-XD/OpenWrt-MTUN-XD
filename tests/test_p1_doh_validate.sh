#!/bin/sh
# P1-0 DoH 响应校验测试
#
# 被测对象：generator/deploy/mihomo-sub 的解析通道
#   doh_valid_host / doh_t / doh_v / doh_len / doh_utf8_ok
#   doh_ip4_shape / doh_ip6_shape / doh_name_shape / doh_validate
#   resolve_host_all（端点切换策略）/ doh_timeout / doh_ep_pin
#
# 返回码：0 成功、1 传输失败、2 CNAME 待追踪、3 解析失败、4 地址安全拒绝、
#         5 合法 NODATA（Status=0 且 Answer 为空数组）。
#
# 解析器：优先 jsonfilter（OpenWrt 实际环境），否则 jq。
# 两者都没有时本脚本不判定任何校验逻辑：打印 SKIP 明细并以退出码 3 结束，
# 不发 PASS，不会被当成通过。
#
# 用法：
#   sh tests/test_p1_doh_validate.sh
#   JSONFILTER=/usr/bin/jsonfilter sh tests/test_p1_doh_validate.sh
#   SRC=generator/deploy/mihomo-sub sh tests/test_p1_doh_validate.sh

SRC=${SRC:-${MIHOMO_SUB_SRC:-generator/deploy/mihomo-sub}}
BASE=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
[ -n "$BASE" ] || BASE=.
[ -f "$SRC" ] || SRC="$BASE/generator/deploy/mihomo-sub"

T_PASS=0
T_FAIL=0
T_SKIP=0

say_pass() { T_PASS=$((T_PASS + 1)); printf 'PASS %s\n' "$1"; }
say_fail() { T_FAIL=$((T_FAIL + 1)); printf 'FAIL %s\n' "$1"; }
say_skip() { T_SKIP=$((T_SKIP + 1)); printf 'SKIP %s\n' "$1"; }

if [ ! -f "$SRC" ]; then
    printf 'FAIL 找不到被测脚本：%s\n' "$SRC"
    printf '合计 PASS=0 FAIL=1 SKIP=0\n'
    exit 1
fi

# ── 解析器探测 ────────────────────────────────────────────────
DOH_JSON=''
DOH_JSON_BIN=''
if [ -n "${JSONFILTER:-}" ] && [ -x "${JSONFILTER}" ]; then
    DOH_JSON=jsonfilter; DOH_JSON_BIN=$JSONFILTER
elif command -v jsonfilter >/dev/null 2>&1; then
    DOH_JSON=jsonfilter; DOH_JSON_BIN=$(command -v jsonfilter)
elif command -v jq >/dev/null 2>&1; then
    DOH_JSON=jq; DOH_JSON_BIN=$(command -v jq)
fi

if [ -z "$DOH_JSON" ]; then
    say_skip '解析器不可用：本机既无 jsonfilter 也无 jq'
    say_skip 'P1-0 响应校验逻辑未被测试，不计为通过'
    say_skip '请在目标 OpenWrt（含 jsonfilter）或已装 jq 的主机重跑'
    say_skip '提示：OpenWrt 自带 jsonfilter；Debian/Ubuntu 可装 jq；Windows 建议 WSL/Linux 或安装 jq'
    printf '合计 PASS=%d FAIL=%d SKIP=%d 退出码=3（未验证）\n' "$T_PASS" "$T_FAIL" "$T_SKIP"
    exit 3
fi
printf '解析器 %s (%s)\n' "$DOH_JSON" "$DOH_JSON_BIN"

TMP=$(mktemp -d 2>/dev/null) || { printf 'FAIL 无法创建临时目录\n'; exit 1; }
trap 'rm -rf "$TMP"' EXIT INT TERM

# ── 抽取被测函数 ──────────────────────────────────────────────
# 抽取要求函数声明顶格（`^名字() {`）。这是生产脚本的现状：33 个函数全部顶格，
# 由 C168 硬断言固化，出现缩进声明即 CI 失败。
# 补丁里形如「 resolve_host_all() {」的行首空格是 unified diff 的上下文标记
# （`+` 新增行、` ` 未改动行），不是源码缩进。核验方式（行号随每次改动浮动，
# 故不在此写死）：`grep -n 'resolve_host_all()' "$SRC" | cat -A`，输出的
# 「<行号>:resolve_host_all() {$」以 `r` 开头、以 `$` 结尾即为顶格。
# 机器断言由 C168 承担，取值实时计算，不依赖任何硬编码行号。
extract() {
    sed -n "/^$1() {/,/^}/p" "$SRC"
}

{
    extract ip6_bad
    extract doh_labels_ok
    extract doh_fetch
    extract ip_bad
    extract ssrf_host_bad
    extract url_parse
    extract redirect_join
    extract doh_valid_host
    extract doh_t
    extract doh_v
    extract doh_len
    extract doh_utf8_ok
    extract doh_json_shape_ok
    extract doh_loopback_allowed
    extract doh_timeout
    extract doh_ep_resolve4
    extract doh_ep_pin
    extract doh_query
    extract doh_ip4_shape
    extract doh_ip6_shape
    extract doh_name_shape
    extract doh_chain_tail
    extract doh_validate
    extract doh_trace
    extract resolve_host_all
    extract resolve_verified
} > "$TMP/lib.sh"

for _f in ip6_bad ip_bad doh_validate doh_chain_tail doh_trace doh_len resolve_host_all; do
    if ! grep -q "^$_f() {" "$TMP/lib.sh"; then
        printf 'FAIL 无法从 %s 抽取函数 %s\n' "$SRC" "$_f"
        printf '合计 PASS=0 FAIL=1 SKIP=0\n'
        exit 1
    fi
done

. "$TMP/lib.sh"

WAN=${WAN:-eth0}
MIHOMO_SUB_DNS_DISABLED=0
export WAN MIHOMO_SUB_DNS_DISABLED DOH_JSON DOH_JSON_BIN

JSON="$TMP/r.json"
WANT=1

# v <期望返回码> <用例说明> [期望地址列表，逗号结尾]
v() {
    _exp=$1
    _msg=$2
    _want_out=$3
    _out=$(doh_validate "$JSON" "$WANT" 2>/dev/null)
    _rc=$?
    if [ "$_rc" -ne "$_exp" ]; then
        say_fail "$_msg（期望 rc=$_exp，实际 rc=$_rc）"
        return 1
    fi
    if [ -n "$_want_out" ]; then
        _got=$(printf '%s' "$_out" | tr '\n' ',')
        if [ "$_got" != "$_want_out" ]; then
            say_fail "$_msg（期望地址 $_want_out，实际 $_got）"
            return 1
        fi
    fi
    say_pass "$_msg"
    return 0
}

put() { printf '%s' "$1" > "$JSON"; }

# ── 1. 正常响应 ───────────────────────────────────────────────
put '{"Status":0,"Answer":[{"name":"a.example.com","type":1,"TTL":60,"data":"1.2.3.4"},{"name":"a.example.com","type":1,"TTL":60,"data":"5.6.7.8"}]}'
v 0 'C01 合法 A 记录，两条地址全部输出' '1.2.3.4,5.6.7.8'

WANT=28
put '{"Status":0,"Answer":[{"name":"a.example.com","type":28,"TTL":60,"data":"2606:4700::1111"}]}'
v 0 'C02 合法 AAAA 记录' '2606:4700::1111'
WANT=1

put '{"Status":0.0,"Answer":[{"name":"a.example.com","type":1,"TTL":60,"data":"1.2.3.4"}]}'
v 0 'C03 Status 为 0.0 时接受'

put '{"Status":0,"Answer":[{"name":"a.example.com","type":1,"TTL":60,"data":"1.2.3.4","extra":{"k":[1,2]}}]}'
v 0 'C04 记录含额外字段不影响校验'

# ── 2. Status ─────────────────────────────────────────────────
put '{"Status":2,"Answer":[{"name":"a.example.com","type":1,"TTL":60,"data":"1.2.3.4"}]}'
v 3 'C05 Status=2 拒绝'

put '{"Status":"0","Answer":[{"name":"a.example.com","type":1,"TTL":60,"data":"1.2.3.4"}]}'
v 3 'C06 Status 为字符串 "0" 拒绝'

put '{"Answer":[{"name":"a.example.com","type":1,"TTL":60,"data":"1.2.3.4"}]}'
v 3 'C07 缺 Status 拒绝'

put '{"Status":null,"Answer":[{"name":"a.example.com","type":1,"TTL":60,"data":"1.2.3.4"}]}'
v 3 'C08 Status=null 拒绝'

# ── 3. Answer 结构与真实长度 ──────────────────────────────────
put '{"Status":0}'
v 5 'C09 缺 Answer 且 Status=0 = 合法 NODATA（rc=5）'

put '{"Status":0,"Answer":[]}'
v 5 'C10 空数组 = 合法 NODATA（rc=5），不是解析失败'

put '{"Status":0,"Answer":{}}'
v 3 'C11 Answer 为对象拒绝'

put '{"Status":0,"Answer":null}'
v 5 'C12 Answer=null 与缺失同义 → NODATA（rc=5）'

put '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"},{}]}'
v 3 'C13 末尾空对象整份拒绝（不得提前结束）'

put '{"Status":0,"Answer":[{},{"type":1,"data":"1.2.3.4"}]}'
v 3 'C14 开头空对象整份拒绝'

put '{"Status":0,"Answer":[{"name":"a.example.com","TTL":60,"type":1,"data":"1.2.3.4"},{"name":"a.example.com","TTL":60,"type":1,"data":"10.0.0.1"}]}'
v 4 'C15 中间夹私网地址：安全拒绝，不返回部分结果'

put '{"Status":0,"Answer":[{"name":"a.example.com","TTL":60,"type":1,"data":"1.2.3.4"},{"name":"a.example.com","TTL":60,"type":1,"data":"192.168.1.1"}]}'
v 4 'C16 第二条为保留段地址，rc=4'

put '{"Status":0,"Answer":[{"name":"a.example.com","TTL":60,"type":1,"data":"1.2.3.4"},{"name":"a.example.com","TTL":60,"type":1,"data":"5.6.7.8"},{"name":"a.example.com","TTL":60,"type":1,"data":"127.0.0.1"}]}'
v 4 'C17 合法 + 合法 + 回环，rc=4'

put '{"Status":0,"Answer":[{"name":"a.example.com","TTL":60,"type":1,"data":"1.2.3.4"},{"name":"a.example.com","TTL":60,"type":1,"data":"5.6.7.8"},{"name":"a.example.com","TTL":60,"type":1,"data":"9.9.9.9"}]}'
v 0 'C18 三条合法地址全部输出' '1.2.3.4,5.6.7.8,9.9.9.9'

put '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"},{"type":1},{"data":"5.6.7.8"},{"type":1,"data":"9.9.9.9"}]}'
v 3 'C19 中间记录缺 data / 缺 type，整份拒绝'

put '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"},{"type":"1","data":"5.6.7.8"}]}'
v 3 'C20 type 为字符串拒绝'

put '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"},{"type":1,"data":null}]}'
v 3 'C21 data=null 拒绝'

put '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"},{"type":1,"data":"1.2.3"},{"type":1,"data":"9.9.9.9"}]}'
v 3 'C22 中间 A 记录格式错误，整份拒绝'

put '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"},{"type":1,"data":"01.2.3.4"}]}'
v 3 'C23 前导零地址整份拒绝'

# ── 4. CNAME 待追踪（本轮不做完整追踪，只确定状态） ───────────
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"cdn.example.net."}]}'
v 2 'C24 只有 CNAME：rc=2 待追踪，不算传输失败'

put '{"Status":0,"Answer":[{"name":"a.example.com","TTL":60,"type":5,"data":"cdn.example.net."},{"name":"a.example.com","TTL":60,"type":1,"data":"1.2.3.4"}]}'
v 2 'C25 CNAME + A 混合：仍为待追踪，不得输出地址'

put '{"Status":0,"Answer":[{"name":"a.example.com","TTL":60,"type":5,"data":"cdn.example.net."},{"name":"a.example.com","TTL":60,"type":5,"data":"edge.example.net."}]}'
v 2 'C26 多条 CNAME 仍为待追踪状态'

put '{"Status":0,"Answer":[{"type":5,"data":""}]}'
v 3 'C27 CNAME 目标为空拒绝'

put '{"Status":0,"Answer":[{"type":5,"data":"bad host name"}]}'
v 3 'C28 CNAME 目标含空格拒绝'

put '{"Status":0,"Answer":[{"name":"a.example.com","TTL":60,"type":5,"data":"cdn.example.net."},{"name":"a.example.com","TTL":60,"type":1,"data":"10.1.2.3"}]}'
v 4 'C29 CNAME + 私网 A：安全拒绝优先，rc=4'

# ── 5. 类型不符 ───────────────────────────────────────────────
put '{"Status":0,"Answer":[{"type":16,"data":"v=spf1"}]}'
v 3 'C30 非 A/AAAA/CNAME 类型拒绝'

put '{"Status":0,"Answer":[{"type":1,"data":"2606:4700::1111"}]}'
v 3 'C31 请求 A 却给 IPv6 字面量拒绝'

WANT=28
put '{"Status":0,"Answer":[{"type":28,"data":"1.2.3.4"}]}'
v 3 'C32 请求 AAAA 却给 IPv4 字面量拒绝'
WANT=1

# ── 6. 编码与完整性 ───────────────────────────────────────────
printf '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"}]}' > "$JSON"
LC_ALL=C awk 'BEGIN { printf "%c", 255 }' >> "$JSON"
v 3 'C33 尾部含 0xFF 字节（非 UTF-8）拒绝'

printf '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"}]' > "$JSON"
v 3 'C34 JSON 截断拒绝'

: > "$JSON"
v 3 'C35 空响应拒绝'

printf '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"}]} trailing' > "$JSON"
v 3 'C36 尾部多余内容拒绝'

printf '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"}]}{"Status":0,"Answer":[{"type":1,"data":"1.2.3.5"}]}' > "$JSON"
v 3 'C36b 两个对象串联（解析器会忽略后半段）拒绝'

printf '{"Status":0,"Answer":[{"name":"a.example.com","TTL":60,"type":1,"data":"1.2.3.4"}]}\n\n' > "$JSON"
v 0 'C36c 末尾仅空白（换行）可接受'

printf '{"Status":0,"Answer":[{"name":"a.example.com","TTL":60,"type":1,"data":"1.2.3.4","note":"\344\270\255\346\226\207"}]}' > "$JSON"
v 0 'C37 合法 UTF-8（扩展字段含中文）可接受'

printf '{"Status":0,"Answer":[{"name":"\355\240\200.example.com","type":1,"data":"1.2.3.4"}]}' > "$JSON"
v 3 'C38 UTF-8 代理区编码拒绝'

printf '{"Status":0,"Answer":[{"name":"\344\270.example.com","type":1,"data":"1.2.3.4"}]}' > "$JSON"
v 3 'C39 UTF-8 截断序列拒绝'

# ── 7. 大小上限 ───────────────────────────────────────────────
awk 'BEGIN {
    b = "{\"Status\":0,\"Answer\":[{\"name\":\"a.example.com\",\"TTL\":60,\"type\":1,\"data\":\"1.2.3.4\"}],\"Pad\":\""
    n = 65537 - length(b) - 2
    printf "%s", b
    for (i = 0; i < n; i++) printf "a"
    printf "\"}"
}' > "$JSON"
_sz=$(wc -c < "$JSON" | tr -d ' ')
if [ "$_sz" -ge 65537 ]; then
    v 3 "C40 响应 $_sz 字节超 64 KiB 拒绝"
else
    say_fail "C40 夹具生成失败（$_sz 字节）"
fi

awk 'BEGIN {
    b = "{\"Status\":0,\"Answer\":[{\"name\":\"a.example.com\",\"TTL\":60,\"type\":1,\"data\":\"1.2.3.4\"}],\"Pad\":\""
    n = 65536 - length(b) - 2
    printf "%s", b
    for (i = 0; i < n; i++) printf "a"
    printf "\"}"
}' > "$JSON"
_sz=$(wc -c < "$JSON" | tr -d ' ')
if [ "$_sz" -le 65536 ]; then
    v 0 "C41 响应 $_sz 字节未超限，正常通过"
else
    say_fail "C41 夹具生成失败（$_sz 字节）"
fi

# ── 8. 记录数 ─────────────────────────────────────────────────
awk 'BEGIN {
    printf "{\"Status\":0,\"Answer\":["
    for (i = 1; i <= 40; i++) {
        if (i > 1) printf ","
        printf "{\"name\":\"a.example.com\",\"TTL\":60,\"type\":1,\"data\":\"1.2.3.%d\"}", i
    }
    printf "]}"
}' > "$JSON"
v 0 'C42 40 条 A 记录全部接受（实现无自行设定的条数上限）'

awk 'BEGIN {
    printf "{\"Status\":0,\"Answer\":["
    for (i = 1; i <= 20; i++) printf "{\"type\":1,\"data\":\"1.2.3.%d\"},", i
    printf "{}]}"
}' > "$JSON"
v 3 'C43 20 条合法之后追加空对象，整份拒绝'

# ── 9. 主机名参数 ─────────────────────────────────────────────
for _h in example.com sub.example.co.uk a x-y.example.com 1.2.3.4; do
    if doh_valid_host "$_h"; then
        say_pass "C44 主机名可接受：$_h"
    else
        say_fail "C44 主机名被误拒：$_h"
    fi
done
for _h in '' '.a.com' '-a.com' 'a b.com' 'a;b.com' 'a/b.com' 'a&b.com' 'a?b.com'; do
    if doh_valid_host "$_h"; then
        say_fail "C45 非法主机名被放行：[$_h]"
    else
        say_pass "C45 非法主机名拒绝：[$_h]"
    fi
done

# ── 10. 端点切换策略 ─────────────────────────────────────────
# 每个端点内部跑完整链追踪（doh_trace）。本节断言「什么时候换端点」以及
# 「换端点后是否从原始主机名重新解析」——不允许把端点 A 的中间结果交给端点 B。
CALLS="$TMP/calls"
EPS_USED="$TMP/eps"
HOSTS="$TMP/hosts"

# stub_query <返回码序列> [端点列表]：定义 doh_query 替身。
# 每次调用记录「端点」与「被查询主机名」，按序列返回 1/2/3/4/5/0。
# 返回 2 时给出不同的 CNAME 目标（c<N>.test），只有显式构造循环时才重复。
STUB_SEQ=''
stub_query() {
    STUB_SEQ=$1
    _eps=${2:-https://a.test/q,https://b.test/q}
    rm -f "$CALLS" "$EPS_USED" "$HOSTS"
    MIHOMO_SUB_DOH=$_eps
    export MIHOMO_SUB_DOH
    doh_query() {
        _n=$(wc -l < "$CALLS" 2>/dev/null | tr -d ' ')
        [ -n "$_n" ] || _n=0
        printf 'x\n' >> "$CALLS"
        printf '%s\n' "$4" >> "$EPS_USED"
        printf '%s\n' "$1" >> "$HOSTS"
        _r=$(printf '%s' "$STUB_SEQ" | cut -d' ' -f $((_n + 1)))
        [ -n "$_r" ] || _r=99
        case "$_r" in
            0) printf '1.2.3.4\n' ;;
            2) printf 'c%s.test\n' "$_n" ;;
        esac
        return "$_r"
    }
}

nlines() { _c=$(wc -l < "$1" 2>/dev/null | tr -d ' '); [ -n "$_c" ] || _c=0; printf '%s' "$_c"; }

switch_case() {
    _name=$1
    _exp=$2
    _seq=$3
    stub_query "$_seq"
    _o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null)
    _rc=$?
    _n=$(nlines "$CALLS")
    if [ "$_rc" -ne "$_exp" ]; then
        say_fail "$_name（期望 rc=$_exp，实际 rc=$_rc，调用 $_n 次）"
        return 1
    fi
    say_pass "$_name（调用 $_n 次）"
    return 0
}

switch_case 'C46 端点1 解析失败(3) → 换端点2 成功' 0 '3 0'
switch_case 'C47 端点1 传输失败(1) → 换端点2 成功' 0 '1 0'
switch_case 'C48 端点1 首跳 CNAME(2) → 同一端点内追踪成功，不换端点' 0 '2 0'
switch_case 'C49 端点1 地址安全拒绝(4) → 立即结束，不换端点' 4 '4 0'
switch_case 'C50 两个端点都传输失败 → 返回 1' 1 '1 1'
switch_case 'C51 两端点都是解析失败(3) → 返回 3' 3 '3 3'

# 端点归属校核：C48 的两次调用必须都在端点 a；C49 只调用一次。
stub_query '2 0'
resolve_host_all a.example.com 3 0 A >/dev/null 2>&1
_n=$(nlines "$CALLS"); _e=$(sort -u "$EPS_USED" | wc -l | tr -d ' ')
if [ "$_n" = 2 ] && [ "$_e" = 1 ]; then
    say_pass 'C48a CNAME 追踪的两次调用都在同一端点（未切端点拼接）'
else
    say_fail "C48a CNAME 追踪跨了端点（调用 $_n 次，端点 $_e 个）"
fi

stub_query '4'
resolve_host_all a.example.com 3 0 A >/dev/null 2>&1
if [ "$(nlines "$CALLS")" = 1 ]; then
    say_pass 'C49a 地址安全拒绝只调用一次（未重试、未切端点）'
else
    say_fail "C49a 地址安全拒绝后仍调用 $(nlines "$CALLS") 次"
fi

# ── 11. 解析器计数：Answer[*] 必须覆盖空对象与后续记录 ──────
len_case() {
    _json=$1
    _exp=$2
    _msg=$3
    printf '%s' "$_json" > "$JSON"
    _got=$(doh_len "$JSON" 2>/dev/null)
    if [ "$_got" = "$_exp" ]; then
        say_pass "$_msg（doh_len=$_got）"
    else
        say_fail "$_msg（期望长度 $_exp，实际 [$_got]）"
    fi
}

len_case '{"Status":0,"Answer":[]}' 0 'C52a 空数组长度为 0'
len_case '{"Status":0,"Answer":[{},{}]}' 2 'C52b 两个空对象长度为 2（空对象计入）'
len_case '{"Status":0,"Answer":[{},{},{"type":1,"data":"1.2.3.4"}]}' 3 'C52c 空对象之后仍有记录，长度为 3'
len_case '{"Status":0,"Answer":[{},{},{},{}]}' 4 'C52d 四个空对象长度为 4'

printf '%s' '{"Status":0,"Answer":[{"type":1,"data":"1.2.3.4"},{"type":1,"data":"5.6.7.8"},{}]}' > "$JSON"
_out=$(doh_validate "$JSON" 1 2>/dev/null)
_rc=$?
if [ "$_rc" = 3 ] && [ -z "$_out" ]; then
    say_pass 'C52e 两条合法 + 尾部空对象：整份拒绝且无地址输出'
else
    say_fail "C52e 两条合法 + 尾部空对象：rc=$_rc out=[$_out]"
fi

# ── 12. DNS 绕过变量必须失效 ────────────────────────────────
CALLS="$TMP/calls"
rm -f "$CALLS"
doh_query() {
    printf 'x\n' >> "$CALLS"
    printf '1.2.3.4\n'
    return 0
}
MIHOMO_SUB_DNS_DISABLED=1
export MIHOMO_SUB_DNS_DISABLED
MIHOMO_SUB_DOH='https://a.test/q'
export MIHOMO_SUB_DOH
_out=$(resolve_host_all a.example.com 3 0 A 2>/dev/null)
_rc=$?
_n=$(wc -l < "$CALLS" 2>/dev/null | tr -d ' ')
if [ "$_rc" = 0 ] && [ "$_n" = 1 ] && [ -n "$_out" ]; then
    say_pass "C53 MIHOMO_SUB_DNS_DISABLED=1 不再跳过解析（调用 $_n 次，rc=0）"
else
    say_fail "C53 MIHOMO_SUB_DNS_DISABLED=1 仍生效或行为异常（rc=$_rc 调用 $_n 次）"
fi
unset MIHOMO_SUB_DNS_DISABLED

rm -f "$CALLS"
doh_query() {
    printf 'x\n' >> "$CALLS"
    return 0
}
MIHOMO_SUB_DOH='https://a.test/q,https://b.test/q'
export MIHOMO_SUB_DOH
_out=$(resolve_host_all a.example.com 3 0 A 2>/dev/null)
_rc=$?
_n=$(wc -l < "$CALLS" 2>/dev/null | tr -d ' ')
if [ "$_rc" = 1 ] && [ -z "$_out" ] && [ "$_n" = 2 ]; then
    say_pass "C54 端点返回空结果按传输失败处理（遍历 $_n 个端点，rc=1）"
else
    say_fail "C54 空结果被当作成功（rc=$_rc 调用 $_n 次 out=[$_out]）"
fi

MIHOMO_SUB_DOH=''
export MIHOMO_SUB_DOH
_out=$(resolve_host_all a.example.com 3 0 A 2>/dev/null)
_rc=$?
if [ "$_rc" = 1 ] && [ -z "$_out" ]; then
    say_pass 'C55 端点为空的异常配置：rc=1，无地址'
else
    say_fail "C55 端点为空的异常配置：rc=$_rc out=[$_out]"
fi
MIHOMO_SUB_DOH='https://a.test/q'
export MIHOMO_SUB_DOH

# ── 13. C4 隔离开关矩阵 ─────────────────────────────────────
lb_case() {
    _allow=$1
    _host=$2
    _exp=$3
    if [ "$_allow" = unset ]; then
        unset MIHOMO_SUB_ALLOW_LOOPBACK
    else
        MIHOMO_SUB_ALLOW_LOOPBACK=$_allow
        export MIHOMO_SUB_ALLOW_LOOPBACK
    fi
    if doh_loopback_allowed "$_host"; then _got=allow; else _got=deny; fi
    if [ "$_got" = "$_exp" ]; then
        say_pass "C56 allow=$_allow host=$_host → $_got"
    else
        say_fail "C56 allow=$_allow host=$_host → $_got（期望 $_exp）"
    fi
}

lb_case unset 127.0.0.1 deny
lb_case 0 127.0.0.1 deny
lb_case 1 127.0.0.1 allow
lb_case 1 ::1 allow
lb_case 1 '[::1]' allow
lb_case 1 127.0.0.2 deny
lb_case 1 ::2 deny
lb_case 1 0.0.0.0 deny
lb_case 1 127.1 deny
lb_case 1 sub.127.0.0.1.nip.io deny
lb_case 2 127.0.0.1 deny
unset MIHOMO_SUB_ALLOW_LOOPBACK

# ── 14. DoH 端点连接固定 ────────────────────────────────────
# 上面两节替换过 doh_query，这里先还原真实实现再打桩
. "$TMP/lib.sh"
pin_case() {
    _stub=$1
    _host=$2
    _exp=$3
    _msg=$4
    doh_ep_resolve4() { printf '%s\n' $_stub; }
    _got=$(doh_ep_pin "$_host" 2>/dev/null)
    if [ "$_got" = "$_exp" ]; then
        say_pass "$_msg（pin=[$_got]）"
    else
        say_fail "$_msg（期望 [$_exp]，实际 [$_got]）"
    fi
}

pin_case '' '223.5.5.5' '223.5.5.5' 'C57a 端点字面量公网 IP 直接固定'
pin_case '' '10.0.0.1' '' 'C57b 端点字面量私网 IP 拒绝'
pin_case '' '127.0.0.1' '' 'C57c 端点字面量回环 IP 拒绝'
pin_case '' '2606:4700::1111' '' 'C57d 端点字面量 IPv6 拒绝（C-3 未在目标 curl 实测）'
pin_case '10.0.0.1 223.5.5.5' 'dns.example.net' '223.5.5.5' 'C57e 域名端点：跳过私网候选，取公网 IPv4'
pin_case '10.0.0.1 192.168.1.1' 'dns.example.net' '' 'C57f 域名端点：候选全为私网 → 拒绝'
pin_case 'not-an-ip 223.6.6.6' 'dns.example.net' '223.6.6.6' 'C57g 域名端点：非法候选被丢弃'
pin_case '' 'dns.example.net' '' 'C57h 域名端点：解析不到 → 拒绝'

rm -f "$CALLS"
doh_fetch() {
    printf '%s|%s|%s|%s\n' "$1" "$3" "$4" "$5" >> "$CALLS"
    return 1
}
doh_ep_pin() { printf '%s' '223.5.5.5'; }

doh_query example.com 1 5 'https://dns.test/resolve' >/dev/null 2>&1
_line=$(cat "$CALLS" 2>/dev/null)
case "$_line" in
    'https://dns.test/resolve?name=example.com&type=1|dns.test|443|223.5.5.5')
        say_pass 'C58a doh_query：URL 保留域名、端口 443、固定 IP 正确' ;;
    *) say_fail "C58a doh_query 参数错误：[$_line]" ;;
esac

rm -f "$CALLS"
doh_query example.com 28 5 'https://dns.test/resolve?x=1' >/dev/null 2>&1
_line=$(cat "$CALLS" 2>/dev/null)
case "$_line" in
    'https://dns.test/resolve?x=1&name=example.com&type=28|dns.test|443|223.5.5.5')
        say_pass 'C58b doh_query：端点已有查询串时用 & 续接' ;;
    *) say_fail "C58b 端点查询串拼接错误：[$_line]" ;;
esac

rm -f "$CALLS"
doh_query example.com 1 5 'https://dns.test:8443/resolve' >/dev/null 2>&1
_line=$(cat "$CALLS" 2>/dev/null)
case "$_line" in
    *'|dns.test|8443|223.5.5.5') say_pass 'C58c doh_query：非默认端口进入 --resolve 键' ;;
    *) say_fail "C58c 非默认端口处理错误：[$_line]" ;;
esac

rm -f "$CALLS"
doh_query example.com 1 5 'http://dns.test/resolve' >/dev/null 2>&1
_rc=$?
if [ "$_rc" = 1 ] && [ ! -s "$CALLS" ]; then
    say_pass 'C58d doh_query：非 https 端点直接拒绝，不发起请求'
else
    say_fail "C58d 非 https 端点未被拒绝（rc=$_rc）"
fi

rm -f "$CALLS"
doh_query example.com 1 5 'https://dns.test:abc/resolve' >/dev/null 2>&1
_rc=$?
if [ "$_rc" = 1 ] && [ ! -s "$CALLS" ]; then
    say_pass 'C58e doh_query：端口非法直接拒绝'
else
    say_fail "C58e 非法端口未被拒绝（rc=$_rc）"
fi

doh_ep_pin() { return 1; }
rm -f "$CALLS"
doh_query example.com 1 5 'https://dns.test/resolve' >/dev/null 2>&1
_rc=$?
if [ "$_rc" = 1 ] && [ ! -s "$CALLS" ]; then
    say_pass 'C58f doh_query：端点无法固定 IP 时不发起请求'
else
    say_fail "C58f 端点无法固定时仍发起请求（rc=$_rc）"
fi

# ── 14b. 端点解析输出过滤（目标 busybox nslookup 实际格式） ──
# pin_case 打过 doh_ep_resolve4 桩，这里还原真实实现
. "$TMP/lib.sh"
mkdir -p "$TMP/bin"
cat > "$TMP/bin/nslookup" <<'STUB'
#!/bin/sh
printf 'Server:\t\t223.5.5.5\nAddress:\t223.5.5.5:53\n\nNon-authoritative answer:\n'
printf 'Name:\tdns.test\nAddress: 223.6.6.6\nAddress: 2400:3200::1\n'
STUB
chmod +x "$TMP/bin/nslookup"
PATH="$TMP/bin:$PATH"
export PATH
_out=$(doh_ep_resolve4 dns.test 2>/dev/null | tr '\n' ' ')
if [ "$(printf '%s' "$_out" | tr -d ' ')" = '223.6.6.6' ]; then
    say_pass "C60a 只保留纯 IPv4 候选（丢弃 :53 回显与 IPv6）：[$_out]"
else
    say_fail "C60a 候选过滤错误：[$_out]"
fi

cat > "$TMP/bin/nslookup" <<'STUB'
#!/bin/sh
printf 'Server:\t\t223.5.5.5\nAddress:\t223.5.5.5:53\n\nName:\tdns.test\nAddress: 2400:3200::1\n'
STUB
_out=$(doh_ep_resolve4 dns.test 2>/dev/null | tr '\n' ' ')
if [ -z "$_out" ]; then
    say_pass 'C60b 只有服务器回显与 IPv6 时无可固定候选'
else
    say_fail "C60b 仍产生候选：[$_out]"
fi
PATH=${PATH#"$TMP/bin:"}

# ── 15. IPv6 格式边界（BusyBox awk 与 gawk 同表） ────────────
ip6_case() {
    _ip=$1
    _exp=$2
    if doh_ip6_shape "$_ip"; then _got=ok; else _got=bad; fi
    if [ "$_got" = "$_exp" ]; then
        say_pass "C59 $_ip → $_got"
    else
        say_fail "C59 $_ip → $_got（期望 $_exp）"
    fi
}

ip6_case '::' ok
ip6_case '::1' ok
ip6_case '1::' ok
ip6_case '1:2:3:4:5:6:7:8' ok
ip6_case '1:2:3:4:5:6:7::' ok
ip6_case '::2:3:4:5:6:7:8' ok
ip6_case '::ffff:1.2.3.4' ok
ip6_case '1:2:3:4:5:6:1.2.3.4' ok
ip6_case '2001:db8::1234' ok
ip6_case 'ABCD:EF01::1' ok
ip6_case '1:2:3:4:5:6:7:8:9' bad
ip6_case '1:2:3:4:5:6:7:8::' bad
ip6_case '1::2::3' bad
ip6_case ':::1' bad
ip6_case '2001:db8::12345' bad
ip6_case 'fe80::1%eth0' bad
ip6_case '' bad
ip6_case '1.2.3.4' bad
ip6_case '1:2:3:4:5:6:7' bad
ip6_case '::1.2.3' bad
ip6_case '12345::1' bad

# ── 16. JSON 根对象完整性（P1-0-1）────────────────────────────
. "$TMP/lib.sh"
shape_case() {
    _exp=$1
    _msg=$2
    printf '%s' "$3" > "$JSON"
    if doh_json_shape_ok "$JSON"; then _got=ok; else _got=bad; fi
    if [ "$_got" = "$_exp" ]; then
        say_pass "$_msg"
    else
        say_fail "$_msg（实际 $_got）"
    fi
}

shape_case ok  'C61 单一根对象通过' '{"Status":0,"Answer":[]}'
shape_case ok  'C62 前导空白通过' '   {"Status":0,"Answer":[]}'
shape_case bad 'C63 根对象前有垃圾字符拒绝' 'garbage{"Status":0,"Answer":[]}'
shape_case bad 'C64 根对象前有字符串拒绝' '"x"{"Status":0,"Answer":[]}'
shape_case bad 'C65 根对象之后还有内容拒绝' '{"Status":0,"Answer":[]}x'
shape_case bad 'C66 两个根对象串联拒绝' '{"Status":0,"Answer":[]}{"Status":0}'
shape_case bad 'C67 括号类型不配对拒绝' '{"Status":0,"Answer":[}'
shape_case bad 'C68 只有空白拒绝' '   '
shape_case bad 'C69 根不是对象（数组）拒绝' '[]'
shape_case bad 'C70 字符串未闭合拒绝' '{"Status":"0}'
shape_case ok  'C71 根对象之后仅空白通过' '{"Status":0,"Answer":[]}
'

# ── 17. Answer 记录结构（P1-0-2）──────────────────────────────
. "$TMP/lib.sh"
rec_case() {
    _exp=$1
    _msg=$2
    printf '%s' "{\"Status\":0,\"Answer\":[$3]}" > "$JSON"
    _out=$(doh_validate "$JSON" 1 2>/dev/null)
    _rc=$?
    if [ "$_rc" = "$_exp" ]; then
        say_pass "$_msg"
    else
        say_fail "$_msg（期望 rc=$_exp，实际 rc=$_rc）"
    fi
}

rec_case 3 'C72 缺 name 字段拒绝' '{"TTL":60,"type":1,"data":"1.2.3.4"}'
rec_case 3 'C73 缺 TTL 字段拒绝' '{"name":"a.example.com","type":1,"data":"1.2.3.4"}'
rec_case 3 'C74 TTL 为字符串拒绝' '{"name":"a.example.com","TTL":"60","type":1,"data":"1.2.3.4"}'
rec_case 3 'C75 TTL 为负数拒绝' '{"name":"a.example.com","TTL":-1,"type":1,"data":"1.2.3.4"}'
rec_case 3 'C76 TTL 超出 2147483647 拒绝' '{"name":"a.example.com","TTL":2147483648,"type":1,"data":"1.2.3.4"}'
rec_case 0 'C77 TTL=0 合法' '{"name":"a.example.com","TTL":0,"type":1,"data":"1.2.3.4"}'
rec_case 3 'C78 owner 名含空标签拒绝' '{"name":"a..b","TTL":60,"type":1,"data":"1.2.3.4"}'
rec_case 3 'C79 owner 名以连字符开头拒绝' '{"name":"-a.example.com","TTL":60,"type":1,"data":"1.2.3.4"}'
rec_case 3 'C80 owner 名为数字拒绝' '{"name":123,"TTL":60,"type":1,"data":"1.2.3.4"}'
rec_case 0 'C81 owner 名为 FQDN（结尾点）合法' '{"name":"a.example.com.","TTL":60,"type":1,"data":"1.2.3.4"}'
rec_case 3 'C82 type=0 拒绝' '{"name":"a.example.com","TTL":60,"type":0,"data":"1.2.3.4"}'
rec_case 3 'C83 name 非法但其余齐全仍拒绝' '{"name":"a b","TTL":60,"type":1,"data":"1.2.3.4"}'

_hl=$(awk 'BEGIN { for (i = 0; i < 64; i++) printf "a" }')
rec_case 3 'C84 owner 名单标签超 63 字符拒绝' "{\"name\":\"$_hl.example.com\",\"TTL\":60,\"type\":1,\"data\":\"1.2.3.4\"}"

# ── 18. HTTPS 传输层：真跑 doh_fetch（curl 替身，P1-0-4）──────
. "$TMP/lib.sh"
DOH_TMP="$TMP/tbody"
DOH_HDR="$TMP/thdr"
DOH_RC="$TMP/trc"
export DOH_TMP DOH_HDR DOH_RC
export STUB_ARGS="$TMP/sargs" STUB_ENV="$TMP/senv" STUB_WAN="$WAN"
mkdir -p "$TMP/bin"
cat > "$TMP/bin/curl" <<'STUB'
#!/bin/sh
# curl 替身：记录参数与关键环境变量，按 STUB_MODE 产出响应
: > "$STUB_ARGS"
prev=''
hdr='/dev/null'
for a in "$@"; do
    printf '%s\n' "$a" >> "$STUB_ARGS"
    [ "$prev" = "-D" ] && hdr=$a
    prev=$a
done
{
    printf 'proxies=%s|%s|%s|%s|%s|%s|%s|%s\n' \
        "${http_proxy-UNSET}" "${https_proxy-UNSET}" "${HTTP_PROXY-UNSET}" "${HTTPS_PROXY-UNSET}" \
        "${ALL_PROXY-UNSET}" "${all_proxy-UNSET}" "${no_proxy-UNSET}" "${NO_PROXY-UNSET}"
    printf 'ca=%s|%s|%s|%s\n' \
        "${CURL_CA_BUNDLE-UNSET}" "${SSL_CERT_FILE-UNSET}" "${SSL_CERT_DIR-UNSET}" "${CURL_HOME-UNSET}"
} > "$STUB_ENV"
hd() { printf 'HTTP/1.1 %s\r\n\r\n' "$1" > "$hdr"; }
case "$STUB_MODE" in
    ok)      hd 200; printf '{"Status":0}'; exit 0 ;;
    code)    hd "$STUB_CODE"; printf 'body'; exit 0 ;;
    tls)     exit 60 ;;
    timeout) exit 28 ;;
    size63)  exit 63 ;;
    big)     hd 200; awk -v n="$STUB_N" 'BEGIN { for (i = 0; i < n; i++) printf "a" }'; exit "${STUB_EXIT:-0}" ;;
esac
exit 1
STUB
chmod +x "$TMP/bin/curl"
PATH="$TMP/bin:$PATH"
export PATH

URL='https://dns.test/resolve?name=a.example.com&type=1'

tf() {
    _m=$1
    _e=$2
    _d=$3
    STUB_MODE=$_m
    export STUB_MODE
    doh_fetch "$URL" 5 dns.test 443 223.5.5.5 > /dev/null 2>&1
    _rc=$?
    if [ "$_rc" = "$_e" ]; then
        say_pass "$_d（rc=$_rc）"
    else
        say_fail "$_d（期望 rc=$_e，实际 rc=$_rc）"
    fi
}

tf ok      0 'C85 HTTPS 200 正常返回'
STUB_CODE=301 tf code 1 'C86 HTTP 301 按传输失败处理'
STUB_CODE=403 tf code 1 'C87 HTTP 403 按传输失败处理'
STUB_CODE=500 tf code 1 'C88 HTTP 500 按传输失败处理'
tf tls     1 'C89 证书校验失败（curl 60）按传输失败处理'
tf timeout 1 'C90 超时（curl 28）按传输失败处理'
tf size63  3 'C91 命中 --max-filesize（curl 63）按超限处理'

STUB_N=65536 STUB_EXIT=0  tf big 0 'C92 正文 65536 字节未超限，接受'
STUB_N=65537 STUB_EXIT=23 tf big 3 'C93 正文 65537 字节超限，拒绝'
STUB_N=200000 STUB_EXIT=23 tf big 3 'C94 未知长度大流量（模拟分块到 200000 字节）超限拒绝'

_sz=$(wc -c < "$DOH_TMP" 2>/dev/null | tr -d ' ')
if [ "$_sz" = 65537 ]; then
    say_pass "C95 落盘被硬截断在 65537 字节（实际 $_sz）"
else
    say_fail "C95 落盘大小异常：[$_sz]"
fi

http_proxy=http://127.0.0.1:1 HTTPS_PROXY=http://127.0.0.1:1 all_proxy=socks5://127.0.0.1:2 no_proxy='*'
export http_proxy HTTPS_PROXY all_proxy no_proxy
STUB_MODE=ok
export STUB_MODE
doh_fetch "$URL" 5 dns.test 443 223.5.5.5 > /dev/null 2>&1
if grep -qx 'proxies=UNSET|UNSET|UNSET|UNSET|UNSET|UNSET|UNSET|UNSET' "$STUB_ENV"; then
    say_pass 'C96 代理变量（含大小写）在子 shell 内全部清空'
else
    say_fail "C96 代理变量未清空：$(head -1 "$STUB_ENV")"
fi
unset http_proxy HTTPS_PROXY all_proxy no_proxy

CURL_CA_BUNDLE=/nonexistent/ca.pem SSL_CERT_FILE=/nonexistent/ca.pem SSL_CERT_DIR=/nonexistent CURL_HOME=/nonexistent
export CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME
doh_fetch "$URL" 5 dns.test 443 223.5.5.5 > /dev/null 2>&1
if grep -qx 'ca=UNSET|UNSET|UNSET|UNSET' "$STUB_ENV"; then
    say_pass 'C97 CA 相关环境变量被清空，信任链不受外部覆盖'
else
    say_fail "C97 CA 变量未清空：$(sed -n 2p "$STUB_ENV")"
fi
unset CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME

_args_ok=1
grep -qx -- '--resolve' "$STUB_ARGS" || _args_ok=0
grep -qx -- 'dns.test:443:223.5.5.5' "$STUB_ARGS" || _args_ok=0
grep -qx -- '--interface' "$STUB_ARGS" || _args_ok=0
grep -qx -- "$WAN" "$STUB_ARGS" || _args_ok=0
grep -qx -- '--noproxy' "$STUB_ARGS" || _args_ok=0
grep -qx -- '*' "$STUB_ARGS" || _args_ok=0
grep -qx -- "$URL" "$STUB_ARGS" || _args_ok=0
grep -qx -- '=https' "$STUB_ARGS" || _args_ok=0
if [ "$_args_ok" = 1 ]; then
    say_pass 'C98 --resolve / --interface / --noproxy / 原始域名 URL 均按预期传入'
else
    say_fail 'C98 curl 参数不符合预期'
fi
if grep -qx -- 'dns.test:443:223.5.5.5' "$STUB_ARGS" && grep -qx -- "$URL" "$STUB_ARGS" \
    && ! grep -q -- '223.5.5.5' <<EOF
$URL
EOF
then
    say_pass 'C99 连接目标用固定 IP，URL 仍是原域名（Host/SNI 不变）'
else
    say_fail 'C99 未固定连接 IP 或 URL 被改成 IP'
fi
PATH=${PATH#"$TMP/bin:"}

# ── 19. （已随 T1 移除）──────────────────────────────────────
# 原 19 节是 tun 旁路预检的 10 条用例（C100–C109）。T1 停用代理通道后
# tun_target_verdict 整函数删除，这些断言按下列归属被承接，故不再保留：
#   地址安全拒绝（原 C104/C105）→ C177 / C178（链端私网、双记录一条私网）
#   字面量回环（原 C106/C107）  → C142 / C143（ssrf_host_bad 对 127.0.0.1、[::1]）
#   字面量公网（原 C108）       → C146 / C154 / C155（公网字面量不发 DoH）
#   DNS 失败不放行（原 C101–C103）→ C188–C191（链中失败、换端点、NODATA 不换端点）
# 空主机名（原 C109）由 19b 节 C197–C200 直接断言 url_parse，缺口已闭合。

# ── 19b. 空主机名（原 C109 缺口补位）─────────────────────────
# url_parse 是直连第一道闸：主机为空即失败，主循环据此回 400 ssrf。
url_parse 'http://' >/dev/null 2>&1
_r=$?
if [ "$_r" = 1 ]; then
    say_pass 'C197 空主机名 http:// 被 url_parse 拒绝'
else
    say_fail "C197 空主机名未被拒绝（rc=$_r）"
fi

url_parse 'http:///path' >/dev/null 2>&1
_r=$?
if [ "$_r" = 1 ]; then
    say_pass 'C198 http:///path（路径无主机）被 url_parse 拒绝'
else
    say_fail "C198 路径无主机未被拒绝（rc=$_r）"
fi

url_parse 'http://user@/x' >/dev/null 2>&1
_r=$?
if [ "$_r" = 1 ]; then
    say_pass 'C199 http://user@/x（userinfo 后主机为空）被 url_parse 拒绝'
else
    say_fail "C199 userinfo 后空主机未被拒绝（rc=$_r）"
fi

url_parse 'https://127.0.0.1:8443/sub' >/dev/null 2>&1
_r=$?
if [ "$_r" = 0 ] && [ "$U_HOST" = '127.0.0.1' ] && [ "$U_PORT" = '8443' ]; then
    say_pass 'C200 对照：带端口 URL 解析出 host=127.0.0.1 port=8443'
else
    say_fail "C200 正常 URL 解析异常（rc=$_r host=[$U_HOST] port=[$U_PORT]）"
fi

url_parse 'HTTPS://127.0.0.1:8443/sub' >/dev/null 2>&1
_r=$?
if [ "$_r" = 0 ] && [ "$U_SCHEME" = 'https' ] && [ "$U_HOST" = '127.0.0.1' ] && [ "$U_PORT" = '8443' ]; then
    say_pass 'C200b 大写协议 HTTPS:// 正常解析，不因大小写被拒'
else
    say_fail "C200b 大写协议解析异常（rc=$_r scheme=[$U_SCHEME] host=[$U_HOST] port=[$U_PORT]）"
fi

for _badport in 0 65536 99999; do
    url_parse "http://127.0.0.1:$_badport/sub" >/dev/null 2>&1
    _r=$?
    if [ "$_r" = 1 ]; then
        say_pass "C200c 非法端口 :$_badport 被 url_parse 拒绝"
    else
        say_fail "C200c 非法端口 :$_badport 未被拒绝（rc=$_r）"
    fi
done

if [ "$(redirect_join 'https://base.example/a/b' 'HTTPS://next.example/c')" = 'HTTPS://next.example/c' ]; then
    say_pass 'C200d 大写协议绝对 Location 被 redirect_join 接受'
else
    say_fail 'C200d 大写协议绝对 Location 被 redirect_join 拒绝'
fi
if [ "$(redirect_join 'HTTPS://base.example/a/b' '//next.example/c')" = 'https://next.example/c' ]; then
    say_pass 'C200e 大写协议基准下的协议相对 Location 继承 https'
else
    say_fail 'C200e 协议相对 Location 未继承大写基准的 https'
fi

# ── 20. 端点端口/主机名与名称长度边界（P1-0-6 / P1-0-7）──────
. "$TMP/lib.sh"
doh_ep_pin() { printf '%s' '223.5.5.5'; }
doh_fetch() { return 0; }
doh_validate() { printf '%s\n' '1.2.3.4'; return 0; }

ep_case() {
    _exp=$1
    _msg=$2
    _ep=$3
    doh_query a.example.com 1 5 "$_ep" > /dev/null 2>&1
    _rc=$?
    if [ "$_rc" = "$_exp" ]; then
        say_pass "$_msg"
    else
        say_fail "$_msg（期望 $_exp，实际 $_rc）"
    fi
}

ep_case 1 'C110 端口 0 拒绝' 'https://dns.test:0/resolve'
ep_case 1 'C111 端口 65536 拒绝' 'https://dns.test:65536/resolve'
ep_case 0 'C112 端口 65535 接受' 'https://dns.test:65535/resolve'
ep_case 1 'C113 端口非数字拒绝' 'https://dns.test:8x/resolve'
ep_case 1 'C114 端口为空拒绝' 'https://dns.test:/resolve'
ep_case 1 'C115 端点主机名含空标签拒绝' 'https://a..b/resolve'
ep_case 1 'C116 端点主机名以连字符开头拒绝' 'https://-dns.test/resolve'
ep_case 1 'C117 端点主机名超长（单标签 64）拒绝' "https://$_hl.test/resolve"

nm_case() {
    _exp=$1
    _msg=$2
    _n=$3
    if doh_name_shape "$_n"; then _got=ok; else _got=bad; fi
    if [ "$_got" = "$_exp" ]; then
        say_pass "$_msg"
    else
        say_fail "$_msg（实际 $_got）"
    fi
}

_long253=$(awk 'BEGIN { s = ""; for (i = 1; i <= 4; i++) { if (i > 1) s = s "."; for (j = 0; j < 63; j++) s = s "a" } print substr(s, 1, 253) }')
_long254=$(awk 'BEGIN { s = ""; for (i = 1; i <= 4; i++) { if (i > 1) s = s "."; for (j = 0; j < 63; j++) s = s "a" } print substr(s, 1, 254) }')
nm_case ok  'C118 名称总长 253 合法' "$_long253"
nm_case bad 'C119 名称总长 254 拒绝' "$_long254"
nm_case bad 'C120 单标签 64 字符拒绝' "$_hl.example.com"
nm_case ok  'C121 结尾点允许（FQDN）' 'a.example.com.'
nm_case bad 'C122 连续点拒绝' 'a..example.com'
nm_case bad 'C123 以连字符开头拒绝' '-a.example.com'
nm_case bad 'C124 以连字符结尾拒绝' 'a-.example.com'
nm_case ok  'C125 下划线标签允许' 'a_b.example.com'
nm_case bad 'C126 空名称拒绝' ''
if doh_valid_host 'a.example.com.'; then
    say_fail 'C127 主机名不允许结尾点（实际放行）'
else
    say_pass 'C127 主机名不允许结尾点'
fi

# ── 22. 合法 NODATA 是独立状态（P1-0-8）──────────────────────
. "$TMP/lib.sh"
WANT=1
put '{"Status":0,"Answer":[]}'
v 5 'C128 A 查询空 Answer → rc=5 合法 NODATA'

put '{"Status":3,"Answer":[]}'
v 3 'C129 Status=3 且空 Answer：Status 优先，不是 NODATA'

printf '{"Status":0,"Answer":[]}x' > "$JSON"
v 3 'C131 空 Answer 但尾部有垃圾：结构检查先拒'

put '{"Status":0,"Answer":[],"Question":[{"name":"a.example.com","type":1}]}'
v 5 'C132 带 Question 的空 Answer → 仍为 NODATA'

WANT=28
put '{"Status":0,"Answer":[]}'
v 5 'C133 AAAA 查询空 Answer → rc=5'
WANT=1

# resolve_host_all 层：NODATA 是最终答案，不换端点（C-4「完整结果即答案」）
NDC="$TMP/nd"
mkdir -p "$NDC" 2>/dev/null
nd_case() {
    _exp=$1
    _msg=$2
    _seq=$3
    _exp_n=$4
    : > "$NDC/calls"
    doh_query() {
        _n=$(wc -l < "$NDC/calls" 2>/dev/null | tr -d ' ')
        [ -n "$_n" ] || _n=0
        printf 'x\n' >> "$NDC/calls"
        _r=$(printf '%s' "$_seq" | cut -d' ' -f $((_n + 1)))
        [ -n "$_r" ] || _r=99
        return "$_r"
    }
    MIHOMO_SUB_DOH='https://a.test/q,https://b.test/q'
    export MIHOMO_SUB_DOH
    _o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null)
    _rc=$?
    _n=$(wc -l < "$NDC/calls" 2>/dev/null | tr -d ' ')
    [ -n "$_n" ] || _n=0
    if [ "$_rc" = "$_exp" ] && [ "$_n" = "$_exp_n" ] && [ -z "$_o" ]; then
        say_pass "$_msg（rc=$_rc 调用=$_n）"
    else
        say_fail "$_msg（期望 rc=$_exp 调用=$_exp_n，实际 rc=$_rc 调用=$_n out=[$_o]）"
    fi
}
# 真实 NODATA 载荷（dns.alidns.com 对 foo.nip.io/AAAA 的实测响应，逐字复制）
put '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Question":{"name":"foo.nip.io.","type":28},"Authority":[{"name":"foo.nip.io.","TTL":600,"type":6,"data":"ns-01.nip.io. dns.nip.io. 20261108 900 900 604800 180"}]}'
v 5 'C150 真实 alidns NODATA 载荷（无 Answer 字段）→ rc=5'

put '{"Status":2,"TC":false,"Question":{"name":"a.example.com.","type":1}}'
v 3 'C151 SERVFAIL 且无 Answer → rc=3，不得当 NODATA'

put '{"Status":0,"Answer":{},"Authority":[]}'
v 3 'C152 Answer 为对象仍拒绝，NODATA 只认缺失/null/空数组'

# 真实 NODATA 载荷（doh.pub 同一查询，Question 是数组）
put '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Question":[{"name":"foo.nip.io.","type":28}],"Authority":[{"name":"foo.nip.io.","type":6,"TTL":169,"data":"ns-01.nip.io. dns.nip.io. 20261108 900 900 604800 180"}]}'
v 5 'C153 真实 doh.pub NODATA 载荷（Question 为数组）→ rc=5'

nd_case 5 'C134 端点1 NODATA → 立即返回 5，不切端点' '5 0' 1
nd_case 5 'C135 端点1 解析失败、端点2 NODATA → 5' '3 5' 2
nd_case 3 'C136 两端点都解析失败 → 3，不得变成 NODATA' '3 3' 2

# ── 23. 非常规 IPv4 写法仍归 SSRF（P1-0-9）───────────────────
# T1 之后直连成了唯一通道，字面量/非常规写法的判定由主循环里的 ssrf_host_bad 承担。
# 这里直接对 ssrf_host_bad 断言，语义与原 tun_target_verdict 的字面量分支一致：
# 4 = 判为内网或非常规写法，0 = 判为公网字面量，且全程不发起 DoH。
. "$TMP/lib.sh"
LIT="$TMP/lit"
mkdir -p "$LIT" 2>/dev/null
literal_verdict() {
    ssrf_host_bad "$1" && { printf '4'; return 0; }
    printf '0'
}
lit_case() {
    _exp=$1
    _msg=$2
    _host=$3
    : > "$LIT/calls"
    resolve_host_all() { printf 'x\n' >> "$LIT/calls"; printf '1.2.3.4\n'; return 0; }
    _rc=$(literal_verdict "$_host")
    _n=$(wc -l < "$LIT/calls" 2>/dev/null | tr -d ' ')
    [ -n "$_n" ] || _n=0
    if [ "$_rc" = "$_exp" ] && [ "$_n" -eq 0 ]; then
        say_pass "$_msg（rc=$_rc，未发起 DoH）"
    else
        say_fail "$_msg（期望 rc=$_exp 且不发 DoH，实际 rc=$_rc DoH=$_n 次）"
    fi
}
lit_case 4 'C137 0x7f000001 → SSRF' '0x7f000001'
lit_case 4 'C138 0x0a000001 → SSRF' '0x0a000001'
lit_case 4 'C139 0177.0.0.1 → SSRF' '0177.0.0.1'
lit_case 4 'C140 2130706433 → SSRF' '2130706433'
lit_case 4 'C141 127.1 → SSRF' '127.1'
lit_case 4 'C142 127.0.0.1 → SSRF' '127.0.0.1'
lit_case 4 'C143 [::1] → SSRF' '[::1]'
lit_case 4 'C144 localhost → SSRF' 'localhost'
lit_case 4 'C145 0x01020304（0x 写法的公网地址）→ 仍拒绝' '0x01020304'
lit_case 0 'C146 1.2.3.4 → 安全，不做 DoH' '1.2.3.4'
lit_case 0 'C154 公网 IPv6 字面量 2606:4700::1111 → 安全，不做 DoH' '2606:4700::1111'
lit_case 0 'C155 带方括号的公网 IPv6 字面量 → 安全' '[2606:4700::1111]'
lit_case 0 'C156 公网 IPv6 字面量 2001:470:142:3::b → 安全' '2001:470:142:3::b'
lit_case 4 'C157 ULA fd00::1 → SSRF' 'fd00::1'
lit_case 4 'C158 链路本地 fe80::1 → SSRF' 'fe80::1'
lit_case 4 'C159 Teredo 2001::1（保留段）→ SSRF' '2001::1'
lit_case 4 'C160 非法 IPv6 2606::zzzz → 拒绝' '2606::zzzz'
lit_case 4 'C161 裸 :: → 拒绝' '::'
lit_case 4 'C162 组数超 8 的 IPv6 → 拒绝' '2606:4700::1111:aaaa:bbbb:cccc:dddd:eeee'

# 非常规写法的判据必须仍在主循环里生效（原 C147 断言的是 tun_target_verdict，
# T1 删掉该函数后，同一条安全属性由主循环的 ssrf_host_bad 承担）。
if grep -q 'if ! doh_loopback_allowed "$U_HOST" && ssrf_host_bad "$U_HOST"; then' "$SRC"; then
    say_pass 'C147 主循环仍用 ssrf_host_bad 拦本机 / 内网目标'
else
    say_fail 'C147 主循环不再调用 ssrf_host_bad（非常规 IPv4 会漏判）'
fi

# ── 24. 端点引导解析超时（P1-0-10）───────────────────────────
. "$TMP/lib.sh"
SLOW="$TMP/slowbin"
mkdir -p "$SLOW" 2>/dev/null
cat > "$SLOW/nslookup" <<'EOS'
#!/bin/sh
case "$1" in
    slow.test) sleep 30; exit 0 ;;
    slow.interrupt) sleep 3; exit 0 ;;
    *) printf 'Name:\t%s\nAddress: 223.5.5.5\n' "$1" ;;
esac
EOS
chmod +x "$SLOW/nslookup"

_t0=$(date +%s)
_out=$(PATH="$SLOW:$PATH" doh_ep_resolve4 slow.test 2>/dev/null)
_rc=$?
_t1=$(date +%s)
_el=$((_t1 - _t0))
if [ -z "$_out" ] && [ "$_el" -le 8 ]; then
    say_pass "C148 引导解析 3 秒超时：无输出、未挂死（${_el}s）"
else
    say_fail "C148 引导解析未超时或输出异常（${_el}s out=[$_out] rc=$_rc）"
fi

# 端点1 引导解析挂死 → 必须超时后切到端点2 并成功
EC="$TMP/ep.calls"
: > "$EC"
doh_fetch() { printf '%s\n' "$1" >> "$EC"; return 0; }
doh_validate() { printf '1.2.3.4\n'; return 0; }
_t0=$(date +%s)
MIHOMO_SUB_DOH='https://slow.test/q,https://fast.test/q'
export MIHOMO_SUB_DOH
_out=$(PATH="$SLOW:$PATH" resolve_host_all a.example.com 3 0 A 2>/dev/null)
_rc=$?
_t1=$(date +%s)
_el=$((_t1 - _t0))
_ep2=$(grep -c 'fast.test' "$EC" 2>/dev/null)
[ -n "$_ep2" ] || _ep2=0
if [ "$_rc" = 0 ] && [ -n "$_out" ] && [ "$_ep2" -ge 1 ] && [ "$_el" -le 12 ]; then
    say_pass "C149 端点1 引导解析超时 → 切到端点2 成功（${_el}s）"
else
    say_fail "C149 未在超时后切换端点（rc=$_rc out=[$_out] ep2=$_ep2 ${_el}s）"
fi

# 临时文件卫生：随机名 + 结束即删（P1-2）
_body=$(sed -n '/^doh_ep_resolve4() {/,/^}/p' "$SRC")
if printf '%s\n' "$_body" | grep -q 'mktemp' && ! printf '%s\n' "$_body" | grep -q 'DOH_EP_OUT'; then
    say_pass 'C163 引导解析临时文件改用 mktemp（不再使用可预测路径/外部覆盖变量）'
else
    say_fail 'C163 引导解析仍使用可预测路径或 DOH_EP_OUT'
fi

_before=$(ls /tmp/mihomo-sub.ep.* 2>/dev/null | wc -l | tr -d ' ')
_out=$(PATH="$SLOW:$PATH" doh_ep_resolve4 fast.test 2>/dev/null)
_after=$(ls /tmp/mihomo-sub.ep.* 2>/dev/null | wc -l | tr -d ' ')
if [ "$_after" -le "$_before" ] && [ -n "$_out" ]; then
    say_pass "C164 解析结束后无临时文件残留（前 $_before 后 $_after，取到 [$_out]）"
else
    say_fail "C164 临时文件残留或解析失败（前 $_before 后 $_after out=[$_out]）"
fi

# 验证旧的固定名路径已废弃：解析不再写 /tmp/mihomo-sub.ep.fixed，预置同名符号
# 链接也影响不到结果。mktemp 的随机性由 C163 静态检查 + C164 运行时间接覆盖，
# 并发下的名称碰撞不在此用例范围内。
ln -sf /dev/null /tmp/mihomo-sub.ep.fixed 2>/dev/null
_out=$(PATH="$SLOW:$PATH" doh_ep_resolve4 fast.test 2>/dev/null)
rm -f /tmp/mihomo-sub.ep.fixed
if [ -n "$_out" ]; then
    say_pass 'C165 旧的固定名路径已废弃：预置同名符号链接不影响解析'
else
    say_fail 'C165 固定名路径仍被使用或解析失败'
fi

# 静态登记检查：确认清理函数登记了 EP_TMP、解析函数赋值并在返回时清空。
# 生命周期正确性（中断时是否真的删除）由 C167 的运行验证覆盖，本条不单独证明。
_cl=$(sed -n '/^cleanup_sub_files() {/,/^}/p' "$SRC")
_ep=$(sed -n '/^doh_ep_resolve4() {/,/^}/p' "$SRC")
if printf '%s\n' "$_cl" | grep -q 'EP_TMP' &&
    printf '%s\n' "$_ep" | grep -q 'EP_TMP=\$_r_f' &&
    printf '%s\n' "$_ep" | grep -q "EP_TMP=''"; then
    say_pass 'C166 引导解析临时文件已登记到 cleanup_sub_files'
else
    say_fail 'C166 引导解析临时文件未登记清理（中断后会残留）'
fi

# C167：真实生产流程中断测试。harness 里放的是生产脚本自己的 doh_timeout /
# doh_ep_resolve4 / cleanup_sub_files，以及从 SRC 原样取出的 trap 行；
# 先轮询等 .ep.* 出现（最多 5 秒，忙等用整数 sleep），确认已进入 mktemp 之后的
# 关键区，再发 TERM，断言退出码 130（trap 路径，未走到函数末尾的 rm -f）
# 且 .ep.* 数量回到起点。轮询超时按 FAIL 处理，不按“前 0 后 0”假通过。
_tr=$(grep -E '^trap ' "$SRC")
_to=$(sed -n '/^doh_timeout() {/,/^}/p' "$SRC")
_ts="$TMP/int_real.sh"
{
    printf '#!/bin/sh\n'
    printf '%s\n' "$_cl"
    printf '%s\n' "$_to"
    printf '%s\n' "$_ep"
    printf '%s\n' "$_tr"
    printf 'PATH="%s:$PATH"\n' "$SLOW"
    printf 'doh_ep_resolve4 slow.interrupt\n'
} > "$_ts"
_epb=$(ls /tmp/mihomo-sub.ep.* 2>/dev/null | wc -l | tr -d ' ')
sh "$_ts" >/dev/null 2>&1 &
_pid=$!
_i=0
while [ "$_i" -lt 5 ]; do
    [ "$(ls /tmp/mihomo-sub.ep.* 2>/dev/null | wc -l | tr -d ' ')" -gt "$_epb" ] && break
    sleep 1
    _i=$((_i + 1))
done
_seen=$(ls /tmp/mihomo-sub.ep.* 2>/dev/null | wc -l | tr -d ' ')
kill -TERM "$_pid" 2>/dev/null
wait "$_pid" 2>/dev/null
_rc=$?
_epa=$(ls /tmp/mihomo-sub.ep.* 2>/dev/null | wc -l | tr -d ' ')
if [ "$_seen" -gt "$_epb" ] && [ "$_rc" = 130 ] && [ "$_epa" -le "$_epb" ]; then
    say_pass "C167 生产解析流程被 TERM 中断：观测到 $_seen 个 .ep.*，退出码 130，结束后 $_epa 个"
elif [ "$_seen" -le "$_epb" ]; then
    say_fail "C167 未观察到临时文件，无法验证中断清理（前 $_epb 观测 $_seen）"
else
    say_fail "C167 中断后清理未生效（rc=$_rc 前 $_epb 后 $_epa）"
fi

# 函数声明风格不变量：全部 34 个函数都在行首声明，无缩进声明。
_bad=$(grep -cE '^[[:space:]]+[A-Za-z_][A-Za-z0-9_]*\(\) *\{' "$SRC" 2>/dev/null || true)
_cnt=$(grep -cE '^[A-Za-z_][A-Za-z0-9_]*\(\) *\{' "$SRC" 2>/dev/null || true)
[ -n "$_bad" ] || _bad=0
[ -n "$_cnt" ] || _cnt=0
_decl=$(grep -n '^resolve_host_all() {' "$SRC" 2>/dev/null | head -1)
if [ "$_bad" = 0 ] && [ "$_cnt" -ge 30 ] && [ -n "$_decl" ]; then
    say_pass "C168 函数声明全部在行首（${_cnt} 个，缩进声明 ${_bad} 个；resolve_host_all 实测在 ${_decl%%:*} 行）"
else
    say_fail "C168 存在缩进声明或声明缺失（缩进 ${_bad} 个，行首 ${_cnt} 个）"
fi

# ── 26. C-2 CNAME 全链追踪（P1-A） ──────────────────────────
# 前面几节用替身覆盖过 doh_validate / doh_query / resolve_host_all，
# 本节重新载入被测函数的原始实现，避免继承上一节的替身。
. "$TMP/lib.sh"
WANT=1
# 两层证据：
#   C169–C184 在 doh_validate 层验证「单份响应内的链尾计算」，
#   C185–C194 在 resolve_host_all / doh_trace 层验证「跨响应跳数、循环、换端点不拼接」。
# 链尾规则：从查询名沿 owner→target 走，出边必须唯一；地址记录只认挂在链尾上的；
# 超 8 跳、成环、出边歧义、链不从查询名开始，一律 rc=3。

# vq <查询名> <期望 rc> <说明> [期望输出，逗号结尾]
vq() {
    _vq=$1
    _e=$2
    _m=$3
    _wo=$4
    _o=$(doh_validate "$JSON" "$WANT" "$_vq" 2>/dev/null)
    _r=$?
    if [ "$_r" -ne "$_e" ]; then
        say_fail "$_m（期望 rc=$_e，实际 rc=$_r，输出 [$_o]）"
        return 1
    fi
    if [ -n "$_wo" ]; then
        _g=$(printf '%s' "$_o" | tr '\n' ',')
        if [ "$_g" != "$_wo" ]; then
            say_fail "$_m（期望输出 $_wo，实际 $_g）"
            return 1
        fi
    fi
    say_pass "$_m"
    return 0
}

# C169 单跳：只有 CNAME，给出链尾供下一跳使用
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"cdn.example.net."}]}'
vq a.example.com 2 'C169 单跳 CNAME：rc=2 且输出链尾' 'cdn.example.net'

# C170 同一响应内两跳 + 链端 A：链尾地址即最终答案
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"b.example.net","type":5,"TTL":60,"data":"c.example.net."},{"name":"c.example.net","type":1,"TTL":60,"data":"1.2.3.4"}]}'
vq a.example.com 0 'C170 单响应两跳 CNAME + 链端 A：追踪完成 rc=0' '1.2.3.4'

# C171 地址挂在中间节点上：等同把中间记录当最终答案，整份拒绝
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"a.example.com","type":1,"TTL":60,"data":"1.2.3.4"}]}'
vq a.example.com 3 'C171 地址 owner 不等于链尾：rc=3，不得当作最终地址'

# C172 同一 owner 两条不同 CNAME：出边歧义
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"a.example.com","type":5,"TTL":60,"data":"d.example.net."}]}'
vq a.example.com 3 'C172 出边歧义（a 同时指向 b 和 d）：rc=3'

# C173 单响应内成环
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"b.example.net","type":5,"TTL":60,"data":"a.example.com."}]}'
vq a.example.com 3 'C173 单响应内 CNAME 成环：rc=3'

# C173b 单响应内自指：走链时第二圈命中已访问集合，不依赖 8 跳上限
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"a.example.com."}]}'
vq a.example.com 3 'C173b 单响应内自指 CNAME（a 指向 a）：rc=3'

# C174 单响应内 9 跳，超过上限
put '{"Status":0,"Answer":[{"name":"h1.test","type":5,"TTL":60,"data":"h2.test"},{"name":"h2.test","type":5,"TTL":60,"data":"h3.test"},{"name":"h3.test","type":5,"TTL":60,"data":"h4.test"},{"name":"h4.test","type":5,"TTL":60,"data":"h5.test"},{"name":"h5.test","type":5,"TTL":60,"data":"h6.test"},{"name":"h6.test","type":5,"TTL":60,"data":"h7.test"},{"name":"h7.test","type":5,"TTL":60,"data":"h8.test"},{"name":"h8.test","type":5,"TTL":60,"data":"h9.test"},{"name":"h9.test","type":5,"TTL":60,"data":"h10.test"}]}'
vq h1.test 3 'C174 单响应内 9 跳 CNAME：rc=3（上限 8）'

# C175 链不从查询名开始：响应里的 CNAME 属于别的主机
put '{"Status":0,"Answer":[{"name":"x.example.com","type":5,"TTL":60,"data":"b.example.net."}]}'
vq a.example.com 3 'C175 CNAME owner 与查询名不符：rc=3'

# C176 大小写与结尾点归一：DNS 名称大小写不敏感
put '{"Status":0,"Answer":[{"name":"A.Example.COM.","type":5,"TTL":60,"data":"B.Example.NET."},{"name":"b.example.net","type":1,"TTL":60,"data":"1.2.3.4"}]}'
vq a.example.com 0 'C176 owner 大小写与结尾点归一后追踪完成' '1.2.3.4'

# C177 链端地址落在私网：安全拒绝优先于「追踪完成」
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"b.example.net","type":1,"TTL":60,"data":"10.0.0.7"}]}'
vq a.example.com 4 'C177 链端 A 为私网地址：rc=4 安全拒绝'

# C178 链端两条 A，一条公网一条私网：整体拒绝
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"b.example.net","type":1,"TTL":60,"data":"1.2.3.4"},{"name":"b.example.net","type":1,"TTL":60,"data":"192.168.1.1"}]}'
vq a.example.com 4 'C178 链端两条 A 中一条私网：rc=4（只校验一部分等同于漏检）'

# C179 不给查询名时保持严格语义：出现 CNAME 即 rc=2，且不输出任何内容
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"b.example.net","type":1,"TTL":60,"data":"1.2.3.4"}]}'
v 2 'C179 未给查询名：CNAME + 最终 A 仍为 rc=2，不输出地址'

# C180 单跳 CNAME + 链端 NODATA 语义分界：只有 CNAME 时不返回 5
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."}]}'
vq a.example.com 2 'C180 只有 CNAME 的响应不得被当成 NODATA(5)'

# C181 CNAME 记录缺 owner 字段：结构失败
put '{"Status":0,"Answer":[{"type":5,"TTL":60,"data":"b.example.net."}]}'
vq a.example.com 3 'C181 CNAME 记录缺 name 字段：rc=3'

# C182 同一 owner 两条相同 CNAME（重复记录）：不算歧义
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"b.example.net","type":1,"TTL":60,"data":"1.2.3.4"}]}'
vq a.example.com 0 'C182 重复的同向 CNAME 不算歧义，追踪完成' '1.2.3.4'

# C183 链尾只输出一次（stdout 只有链尾名，不含中间节点）
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"b.example.net."},{"name":"b.example.net","type":5,"TTL":60,"data":"c.example.net."}]}'
_o=$(doh_validate "$JSON" 1 a.example.com 2>/dev/null)
if [ "$_o" = 'c.example.net' ]; then
    say_pass 'C183 两跳且无地址：只输出链尾 c.example.net'
else
    say_fail "C183 链尾输出不正确：[$_o]"
fi

# C184 链尾长度合法但超出标签数上限的域名已由 doh_name_shape 拦截（对照）
put '{"Status":0,"Answer":[{"name":"a.example.com","type":5,"TTL":60,"data":"a..b"}]}'
vq a.example.com 3 'C184 CNAME 目标含空标签：rc=3'

# ── 27. doh_trace / resolve_host_all 跨响应追踪 ─────────────
# 用替身控制「每次独立请求」的返回码，验证跳数上限、循环检测、
# 以及链中途失败后换端点是否从头解析（C-4 禁止跨端点拼接）。

# 8 跳边界：8 次 CNAME 之后成功
_seq=$(awk 'BEGIN { for (i = 1; i <= 8; i++) printf "2 "; printf "0" }')
stub_query "$_seq" 'https://a.test/q'
_o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null); _r=$?
if [ "$_r" = 0 ] && [ "$_o" = '1.2.3.4' ] && [ "$(nlines "$CALLS")" = 9 ]; then
    say_pass 'C185 8 跳 CNAME 后取到最终地址：rc=0，共 9 次独立请求'
else
    say_fail "C185 8 跳边界不正确（rc=$_r，out=[$_o]，调用 $(nlines "$CALLS") 次）"
fi

# 9 跳超限
_seq=$(awk 'BEGIN { for (i = 1; i <= 9; i++) printf "2 "; printf "0" }')
stub_query "$_seq" 'https://a.test/q'
_o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null); _r=$?
if [ "$_r" = 3 ]; then
    say_pass 'C186 9 跳 CNAME 超过上限：rc=3（解析失败，不是传输失败）'
else
    say_fail "C186 9 跳未被拒绝（rc=$_r，out=[$_o]）"
fi

# 循环：链尾回到已访问名称
stub_query '2'
doh_query() {
    printf 'x\n' >> "$CALLS"
    printf '%s\n' "$1" >> "$HOSTS"
    case "$1" in
        a.example.com) printf 'b.example.net\n' ;;
        b.example.net) printf 'a.example.com\n' ;;
        *) printf 'z.example.net\n' ;;
    esac
    return 2
}
o_res=$(resolve_host_all a.example.com 3 0 A 2>/dev/null); r_res=$?
if [ "$r_res" = 3 ]; then
    say_pass 'C187 CNAME 成环（a→b→a）：rc=3，检测到循环即停'
else
    say_fail "C187 循环未被拒绝（rc=$r_res，out=[$o_res]）"
fi

# 链中途地址安全拒绝
stub_query '2 4' 'https://a.test/q'
_o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null); _r=$?
if [ "$_r" = 4 ] && [ "$(nlines "$CALLS")" = 2 ]; then
    say_pass 'C188 链端返回安全拒绝(4)：rc=4，立即结束'
else
    say_fail "C188 链端安全拒绝未生效（rc=$_r，调用 $(nlines "$CALLS") 次）"
fi

# 链端 NODATA：最终答案，不换端点
stub_query '2 5' 'https://a.test/q,https://b.test/q'
_o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null); _r=$?
if [ "$_r" = 5 ] && [ "$(nlines "$CALLS")" = 2 ]; then
    say_pass 'C189 链端 NODATA(5)：rc=5，不换端点'
else
    say_fail "C189 链端 NODATA 处理不正确（rc=$_r，调用 $(nlines "$CALLS") 次）"
fi

# 链中途传输失败 → 换端点从头解析（不拼接）：seq 2 1 0，第三跳必须是原始主机名
stub_query '2 1 0'
_o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null); _r=$?
_last_host=$(sed -n '3p' "$HOSTS" 2>/dev/null)
_eps_count=$(sort -u "$EPS_USED" | wc -l | tr -d ' ')
if [ "$_r" = 0 ] && [ "$_last_host" = 'a.example.com' ] && [ "$_eps_count" = 2 ]; then
    say_pass 'C190 链中途传输失败：换端点后从原始主机名重跑整链（未拼接中间结果）'
else
    say_fail "C190 换端点行为不正确（rc=$_r，第三次查询 [$_last_host]，端点 $_eps_count 个）"
fi

# 链中途解析失败 → 同样换端点重跑
stub_query '2 3 0'
_o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null); _r=$?
_last_host=$(sed -n '3p' "$HOSTS" 2>/dev/null)
if [ "$_r" = 0 ] && [ "$_last_host" = 'a.example.com' ]; then
    say_pass 'C191 链中途解析失败：换端点从头重跑，仍返回可用地址'
else
    say_fail "C191 链中途解析失败的处理不正确（rc=$_r，第三次查询 [$_last_host]）"
fi

# 单跳即可：正常响应不受链逻辑影响
stub_query '0' 'https://a.test/q'
_o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null); _r=$?
if [ "$_r" = 0 ] && [ "$_o" = '1.2.3.4' ] && [ "$(nlines "$CALLS")" = 1 ]; then
    say_pass 'C192 无 CNAME 的正常响应仍只发一次请求'
else
    say_fail "C192 正常响应被多余请求影响（rc=$_r，调用 $(nlines "$CALLS") 次）"
fi

# 链尾主机名非法（替身给出带空格的名称）：按解析失败处理，不再发出请求
stub_query '2' 'https://a.test/q'
doh_query() {
    printf 'x\n' >> "$CALLS"
    printf 'bad host\n'
    return 2
}
_o=$(resolve_host_all a.example.com 3 0 A 2>/dev/null); _r=$?
if [ "$_r" = 3 ] && [ "$(nlines "$CALLS")" = 1 ]; then
    say_pass 'C193 链尾名非法（含空格）：rc=3，不再把非法名当下一跳'
else
    say_fail "C193 非法链尾未被拒绝（rc=$_r，调用 $(nlines "$CALLS") 次，out=[$_o]）"
fi

# AAAA 请求同样走链追踪
stub_query '2 0' 'https://a.test/q'
_o=$(resolve_host_all a.example.com 3 0 AAAA 2>/dev/null); _r=$?
if [ "$_r" = 0 ] && [ "$(nlines "$CALLS")" = 2 ]; then
    say_pass 'C194 AAAA 请求同样执行 CNAME 链追踪'
else
    say_fail "C194 AAAA 链追踪不正确（rc=$_r，调用 $(nlines "$CALLS") 次）"
fi

# 原 C195 / C196 断言的是 tun 旁路预检对「链追踪失败 / 链端安全拒绝」的传播。
# T1 删掉预检后不再有双地址族的合并结论，同一条属性由直连路径承担：
#   C188（链端 4 立即结束）、C189（链端 5 不换端点）、C190 / C191（链中失败换端点重跑）。

# ── 29. resolve_verified：A 无记录时回退 AAAA ─────────────────
# A 正常时不得查 AAAA；A 返回安全拒绝(4)时立即结束；只有 A 无记录/失败才回退。
resolve_host_all() {
    case "$4" in
        A) printf '1.2.3.4\n'; return 0 ;;
        AAAA) printf 'called\n' >&2; return 9 ;;
    esac
}
_o=$(resolve_verified a.example.com 3 0 2>/dev/null); _r=$?
if [ "$_r" = 0 ] && [ "$_o" = '1.2.3.4' ]; then
    say_pass 'C200f A 正常时只查 A，不额外查 AAAA'
else
    say_fail "C200f A 正常路径异常（rc=$_r out=[$_o]）"
fi

resolve_host_all() {
    case "$4" in
        A) return 5 ;;
        AAAA) printf '2606:4700::1111\n'; return 0 ;;
    esac
}
_o=$(resolve_verified a.example.com 3 0 2>/dev/null); _r=$?
if [ "$_r" = 0 ] && [ "$_o" = '2606:4700::1111' ]; then
    say_pass 'C200g A 返回 NODATA 时回退 AAAA 并输出校验过的 IPv6'
else
    say_fail "C200g AAAA 回退异常（rc=$_r out=[$_o]）"
fi

resolve_host_all() {
    if [ "$4" = A ]; then return 4; fi
    printf 'called\n' >&2
    return 9
}
_o=$(resolve_verified a.example.com 3 0 2>/dev/null); _r=$?
if [ "$_r" = 4 ] && [ -z "$_o" ]; then
    say_pass 'C200h A 安全拒绝即终止，不查 AAAA'
else
    say_fail "C200h A 安全拒绝未立即终止（rc=$_r out=[$_o]）"
fi

resolve_host_all() {
    case "$4" in
        A) return 5 ;;
        AAAA) return 4 ;;
    esac
}
_o=$(resolve_verified a.example.com 3 0 2>/dev/null); _r=$?
if [ "$_r" = 4 ] && [ -z "$_o" ]; then
    say_pass 'C200i AAAA 安全拒绝也传播为 4'
else
    say_fail "C200i AAAA 安全拒绝未传播（rc=$_r out=[$_o]）"
fi

resolve_host_all() {
    case "$4" in
        A) return 1 ;;
        AAAA) return 5 ;;
    esac
}
_o=$(resolve_verified a.example.com 3 0 2>/dev/null); _r=$?
if [ "$_r" = 5 ]; then
    say_pass 'C200j 两族均无记录时返回 NODATA(5)'
else
    say_fail "C200j 两族均无记录返回码异常（rc=$_r）"
fi

# ── 28. 汇总 ─────────────────────────────────────────────────
printf '合计 PASS=%d FAIL=%d SKIP=%d\n' "$T_PASS" "$T_FAIL" "$T_SKIP"
[ "$T_FAIL" -eq 0 ] || exit 1
exit 0
