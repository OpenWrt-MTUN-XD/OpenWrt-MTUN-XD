#!/bin/sh
# P1-E 证据：C-4 双轨（回环开关两态）+ P1-7 DoH 证书校验 + P1-6 真实抓包
#
# 被测对象：generator/deploy/mihomo-sub
#   S1–S4     静态：doh_fetch 的 TLS 参数与信任来源
#   C201–C204 P1-7：正常 / 自签 / 主机名不符 / 过期 四张证书实连本地 TLS 端点
#   C209–C215 C-4：CGI 双轨（MIHOMO_SUB_ALLOW_LOOPBACK 0/1）对回环、私网、跨跳目标
#   C216–C218 P1-6：真实拉取 + tcpdump，断言 443 目标集合与系统 DNS 查询名
#
# 依赖：curl、openssl、python3。
#   C201 与 C216–C218 需 root（前者临时 CA 装入系统信任并在结束时移除，后者抓包）。
#   C216–C218 还需 P1E_NET=1：抓包断言的是「整条链只有我们自己的流量」，
#   共享 / 有背景流量的主机（含 CI runner）会抓到无关的 DNS 与 443 连接，
#   因此默认关闭，只在受控主机上显式开启。
# 缺依赖或未开启 P1E_NET 的段落记 SKIP，不计 PASS。
set -u

SRC=${SRC:-${MIHOMO_SUB_SRC:-generator/deploy/mihomo-sub}}
BASE=$(CDPATH= cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd)
[ -n "$BASE" ] || BASE=.
[ -f "$SRC" ] || SRC="$BASE/generator/deploy/mihomo-sub"

T_PASS=0
T_FAIL=0
T_SKIP=0
say_pass() { T_PASS=$((T_PASS + 1)); printf 'PASS %s\n' "$1"; }
say_fail() { T_FAIL=$((T_FAIL + 1)); printf 'FAIL %s\n' "$1"; }
say_skip() { T_SKIP=$((T_SKIP + 1)); printf 'SKIP %s\n' "$1"; }

[ -f "$SRC" ] || { printf 'FAIL 找不到被测脚本：%s\n' "$SRC"; exit 1; }

PY=${PYTHON:-python3}
OPENSSL=${OPENSSL:-openssl}
CURL=${CURL:-curl}
command -v "$PY" >/dev/null 2>&1 || { printf 'FAIL 缺少 python3\n'; exit 1; }
command -v "$CURL" >/dev/null 2>&1 || { printf 'FAIL 缺少 curl\n'; exit 1; }

TMP=$(mktemp -d "${TMPDIR:-/tmp}/p1e.XXXXXX") || exit 1
PIDS=''
CA_INSTALLED=0

cleanup() {
    [ -n "$PIDS" ] && kill $PIDS 2>/dev/null
    if [ "$CA_INSTALLED" = 1 ]; then
        rm -f /usr/local/share/ca-certificates/p1e-evidence-ca.crt 2>/dev/null
        update-ca-certificates --fresh >/dev/null 2>&1
    fi
    # P1E_KEEP=1 保留夹具目录，供复核时复看证书与抓包
    if [ "${P1E_KEEP:-0}" = 1 ]; then
        printf 'INFO 夹具保留在 %s\n' "$TMP"
    else
        rm -rf "$TMP"
    fi
}
trap cleanup EXIT INT TERM

IS_ROOT=0
[ "$(id -u)" = 0 ] && IS_ROOT=1
SUDO=''
if [ "$IS_ROOT" = 0 ]; then
    sudo -n true 2>/dev/null && SUDO='sudo -n'
fi

extract() { sed -n "/^$1() {/,/^}/p" "$SRC"; }

free_port() {
    "$PY" - <<'PY'
import socket
s = socket.socket()
s.bind(('127.0.0.1', 0))
print(s.getsockname()[1])
s.close()
PY
}

wait_port() {
    "$PY" - "$1" "${2:-127.0.0.1}" <<'PY'
import socket, sys
host = sys.argv[2]
s = socket.socket(socket.AF_INET6 if ':' in host else socket.AF_INET)
s.settimeout(0.2)
sys.exit(0 if s.connect_ex((host, int(sys.argv[1]))) == 0 else 1)
PY
}

# ── 1. 静态：TLS 信任来源与固定方式 ───────────────────────────
extract doh_fetch > "$TMP/doh_fetch.sh"
grep -q '^doh_fetch() {' "$TMP/doh_fetch.sh" || { printf 'FAIL 无法抽取 doh_fetch\n'; exit 1; }
BODY=$(cat "$TMP/doh_fetch.sh")
case "$BODY" in
    *' -k '*)       say_fail 'S1 doh_fetch 出现 -k（关闭证书校验）' ;;
    *'--insecure'*) say_fail 'S1 doh_fetch 出现 --insecure' ;;
    *)              say_pass 'S1 doh_fetch 无 -k / --insecure' ;;
esac
case "$BODY" in
    *'--cacert'*) say_fail 'S2 doh_fetch 指定 --cacert（绕过系统信任）' ;;
    *'unset CURL_CA_BUNDLE'*) say_pass 'S2 清空 CA 环境变量，信任只来自系统 CA' ;;
    *) say_fail 'S2 未见 CA 环境变量清空' ;;
esac
case "$BODY" in
    *'--tlsv1.2'*) case "$BODY" in
        *"--proto '=https'"*) say_pass 'S3 强制 TLS 1.2+ 且协议限定 https' ;;
        *) say_fail 'S3 缺少 --proto 限定' ;;
    esac ;;
    *) say_fail 'S3 缺少 --tlsv1.2' ;;
esac
case "$BODY" in
    *'--resolve "$3:$4:$5"'*) say_pass 'S4 连接目标由 --resolve 固定，URL 保留原域名（SNI 与 Host 不变）' ;;
    *) say_fail 'S4 未见 --resolve 固定写法' ;;
esac

# ── 2. P1-7：证书校验 ────────────────────────────────────────
gen_certs() {
    D=$TMP/certs
    mkdir -p "$D"
    # Git Bash / MSYS2 会把 -subj '/CN=...' 当路径改写；该环境用 '//CN=...' 保留
    # 前导斜杠，Linux 上保持标准 '/CN=...'。不改被测脚本，只影响测试夹具。
    case "${MSYSTEM:-}:${OSTYPE:-}" in
        MINGW*|MSYS*|UCRT*|CLANG*|*:cygwin|*:msys) SUBJ_SLASH='/' ;;
        *)                                         SUBJ_SLASH='' ;;
    esac
    cat > "$D/ca.cnf" <<'CNF'
[req]
distinguished_name = dn
prompt = no
[dn]
CN = P1E Evidence CA
[v3_ca]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
CNF
    "$OPENSSL" req -x509 -newkey rsa:2048 -nodes -sha256 -days 2 \
        -keyout "$D/ca.key" -out "$D/ca.crt" -config "$D/ca.cnf" -extensions v3_ca >/dev/null 2>&1 || return 1
    cat > "$D/ext.cnf" <<'EXT'
[v3_leaf]
basicConstraints = CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt
[alt]
DNS.1 = doh.test
EXT
    sed 's/DNS.1 = doh.test/DNS.1 = other.test/' "$D/ext.cnf" > "$D/ext-wrong.cnf"

    "$OPENSSL" req -newkey rsa:2048 -nodes -sha256 -subj "${SUBJ_SLASH}/CN=doh.test" \
        -keyout "$D/good.key" -out "$D/good.csr" >/dev/null 2>&1 || return 1
    "$OPENSSL" x509 -req -sha256 -days 1 -in "$D/good.csr" \
        -CA "$D/ca.crt" -CAkey "$D/ca.key" -CAcreateserial \
        -extfile "$D/ext.cnf" -extensions v3_leaf -out "$D/good.crt" >/dev/null 2>&1 || return 1

    "$OPENSSL" req -newkey rsa:2048 -nodes -sha256 -subj "${SUBJ_SLASH}/CN=other.test" \
        -keyout "$D/wrong.key" -out "$D/wrong.csr" >/dev/null 2>&1 || return 1
    "$OPENSSL" x509 -req -sha256 -days 1 -in "$D/wrong.csr" \
        -CA "$D/ca.crt" -CAkey "$D/ca.key" -CAcreateserial \
        -extfile "$D/ext-wrong.cnf" -extensions v3_leaf -out "$D/wrong.crt" >/dev/null 2>&1 || return 1

    "$OPENSSL" req -x509 -newkey rsa:2048 -nodes -sha256 -days 1 -subj "${SUBJ_SLASH}/CN=doh.test" \
        -addext 'subjectAltName=DNS:doh.test' \
        -keyout "$D/self.key" -out "$D/self.crt" >/dev/null 2>&1 || return 1

    mkdir -p "$D/db/newcerts"
    : > "$D/db/index.txt"
    printf '1000\n' > "$D/db/serial"
    # openssl 只转换命令行参数，不会转换 -config 文件里的路径；MSYS 下需要
    # 提前把 CA 配置里的目录/证书/私钥写成 Windows 路径，否则 ca 命令读不到文件。
    case "${MSYSTEM:-}:${OSTYPE:-}" in
        MINGW*|MSYS*|UCRT*|CLANG*|*:cygwin|*:msys)
            CA_DB_DIR=$(cygpath -m "$D/db" 2>/dev/null || printf '%s' "$D/db")
            CA_CERT=$(cygpath -m "$D/ca.crt" 2>/dev/null || printf '%s' "$D/ca.crt")
            CA_KEY=$(cygpath -m "$D/ca.key" 2>/dev/null || printf '%s' "$D/ca.key")
            ;;
        *)
            CA_DB_DIR=$D/db
            CA_CERT=$D/ca.crt
            CA_KEY=$D/ca.key
            ;;
    esac
    cat > "$D/ca-db.cnf" <<CNFD
[ca]
default_ca = d
[d]
dir = $CA_DB_DIR
database = \$dir/index.txt
new_certs_dir = \$dir/newcerts
serial = \$dir/serial
certificate = $CA_CERT
private_key = $CA_KEY
policy = p
default_md = sha256
[p]
commonName = supplied
CNFD
    "$OPENSSL" req -newkey rsa:2048 -nodes -sha256 -subj "${SUBJ_SLASH}/CN=doh.test" \
        -keyout "$D/exp.key" -out "$D/exp.csr" >/dev/null 2>&1 || return 1
    "$OPENSSL" ca -batch -config "$D/ca-db.cnf" -in "$D/exp.csr" \
        -out "$D/exp.crt" -extfile "$D/ext.cnf" -extensions v3_leaf \
        -startdate 20200101000000Z -enddate 20200102000000Z >/dev/null 2>&1 || return 1

    # 自检：好证书未过期、过期证书确实过期，避免夹具本身不可信
    "$OPENSSL" x509 -in "$D/good.crt" -noout -checkend 0 >/dev/null 2>&1 || return 1
    "$OPENSSL" x509 -in "$D/exp.crt" -noout -checkend 0 >/dev/null 2>&1 && return 1
    return 0
}

cat > "$TMP/tls.py" <<'PY'
import http.server, ssl, sys
port, cert, key = int(sys.argv[1]), sys.argv[2], sys.argv[3]
body = b'{"Status":0,"Answer":[{"name":"example.com.","type":1,"TTL":60,"data":"93.184.216.34"}]}'
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass
    def do_GET(self):
        self.send_response(200)
        self.send_header('Content-Type', 'application/dns-json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
srv = http.server.ThreadingHTTPServer(('127.0.0.1', port), H)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(cert, key)
srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
srv.serve_forever()
PY

start_tls() {
    "$PY" "$TMP/tls.py" "$3" "$1" "$2" >"$TMP/tls-$3.log" 2>&1 &
    PIDS="$PIDS $!"
    _i=0
    while [ "$_i" -lt 50 ]; do
        wait_port "$3" && return 0
        _i=$((_i + 1))
        sleep 0.1
    done
    return 1
}

if ! command -v "$OPENSSL" >/dev/null 2>&1; then
    say_skip 'P1-7 缺少 openssl（安装 openssl 后可运行四条证书实连用例）'
elif ! gen_certs; then
    say_fail 'P1-7 证书夹具生成失败（openssl 存在，但生成 CA/叶证书失败；见下方环境检查）'
else
    if [ -n "$SUDO" ]; then
        $SUDO cp "$TMP/certs/ca.crt" /usr/local/share/ca-certificates/p1e-evidence-ca.crt 2>/dev/null &&
            $SUDO update-ca-certificates >/dev/null 2>&1 && CA_INSTALLED=1
    elif [ "$IS_ROOT" = 1 ]; then
        cp "$TMP/certs/ca.crt" /usr/local/share/ca-certificates/p1e-evidence-ca.crt 2>/dev/null &&
            update-ca-certificates >/dev/null 2>&1 && CA_INSTALLED=1
    fi

    P_GOOD=$(free_port); P_WRONG=$(free_port); P_SELF=$(free_port); P_EXP=$(free_port)
    start_tls "$TMP/certs/good.crt"  "$TMP/certs/good.key"  "$P_GOOD"
    start_tls "$TMP/certs/wrong.crt" "$TMP/certs/wrong.key" "$P_WRONG"
    start_tls "$TMP/certs/self.crt"  "$TMP/certs/self.key"  "$P_SELF"
    start_tls "$TMP/certs/exp.crt"   "$TMP/certs/exp.key"   "$P_EXP"

    # doh_fetch 用 --resolve 把连接固定到 127.0.0.1，故 WAN 绑回环。
    # 本节只验证书，地址安全由 C-4 节覆盖。
    WAN=lo
    export WAN
    DOH_TMP=$TMP/f.body; DOH_HDR=$TMP/f.hdr; DOH_RC=$TMP/f.rc
    export DOH_TMP DOH_HDR DOH_RC
    . "$TMP/doh_fetch.sh"

    tls_case() {
        _port=$1; _want=$2; _msg=$3; _need_body=$4
        : > "$DOH_TMP"; : > "$DOH_HDR"; rm -f "$DOH_RC"
        doh_fetch "https://doh.test:$_port/dns-query?name=example.com&type=1" 5 doh.test "$_port" 127.0.0.1 >/dev/null 2>&1
        _rc=$?
        if [ "$_rc" != "$_want" ]; then
            say_fail "$_msg（rc=$_rc，期望 $_want）"
            return
        fi
        if [ "$_need_body" = 1 ]; then
            if grep -q '93.184.216.34' "$DOH_TMP" 2>/dev/null; then
                say_pass "$_msg（rc=0，正文含答案）"
            else
                say_fail "$_msg（rc=0 但正文无答案，疑似空成功）"
            fi
            return
        fi
        if [ -s "$DOH_TMP" ]; then
            say_fail "$_msg（rc=$_rc，但写入了正文，失败不彻底）"
        else
            say_pass "$_msg（rc=$_rc，无正文）"
        fi
    }

    if [ "$CA_INSTALLED" = 1 ]; then
        tls_case "$P_GOOD" 0 'C201 正常证书：doh.test 由本地 CA 签发，系统信任后握手通过' 1
    else
        say_skip 'C201 正常证书用例需 root 安装临时 CA，未运行'
    fi
    tls_case "$P_SELF"  1 'C202 自签证书：链不可信，握手失败' 0
    tls_case "$P_WRONG" 1 'C203 主机名不符：证书为 other.test，SNI 为 doh.test，校验失败' 0
    tls_case "$P_EXP"   1 'C204 过期证书：可信 CA 签发但已过期，校验失败' 0

    kill $PIDS 2>/dev/null
    PIDS=''
fi

# ── 3. C-4 双轨：CGI 对回环 / 私网 / 跨跳目标 ─────────────────
cat > "$TMP/httpd.py" <<'PY'
import http.server, socket, sys
bind, port = sys.argv[1], int(sys.argv[2])
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass
    def do_GET(self):
        if self.path.startswith('/r-int'):
            self.send_response(302)
            self.send_header('Location', 'http://192.168.1.1/x')
            self.end_headers()
            return
        body = b'port: 7890\nsocks-port: 7891\n'
        self.send_response(200)
        self.send_header('Content-Type', 'text/plain')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
class S(http.server.ThreadingHTTPServer):
    address_family = socket.AF_INET6 if ':' in bind else socket.AF_INET
S((bind, port), H).serve_forever()
PY

start_http() {
    "$PY" "$TMP/httpd.py" "$1" "$2" >"$TMP/httpd-$2.log" 2>&1 &
    PIDS="$PIDS $!"
    _i=0
    while [ "$_i" -lt 50 ]; do
        wait_port "$2" "$1" && return 0
        _i=$((_i + 1))
        sleep 0.1
    done
    return 1
}

P_FIX=$(free_port)
start_http 127.0.0.1 "$P_FIX"
IPV6_OK=0
P_FIX6=''
if [ -f /proc/net/if_inet6 ]; then
    P_FIX6=$(free_port)
    start_http ::1 "$P_FIX6" && IPV6_OK=1
fi

printf 'secret: "p1e"\n' > "$TMP/cfg"
AUTH='Bearer p1e'

call_cgi() {
    _url=$1; _loop=$2
    _len=$(printf '%s' "$_url" | wc -c | tr -d ' ')
    printf '%s' "$_url" | env \
        REQUEST_METHOD=POST CONTENT_LENGTH="$_len" \
        HTTP_AUTHORIZATION="$AUTH" HTTP_HOST=router.example \
        QUERY_STRING='route=direct' \
        MIHOMO_SUB_ALLOW_LOOPBACK="$_loop" \
        MIHOMO_SUB_CONFIG="$TMP/cfg" \
        sh "$SRC" > "$TMP/out" 2>"$TMP/err"
}
status_of() { sed -n 's/^Status: //p' "$TMP/out" | head -1 | tr -d '\r' | awk '{print $1}'; }
reason_of() { sed -n 's/^X-Sub-Reason: //p' "$TMP/out" | head -1 | tr -d '\r'; }
body_of() { sed '1,/^[[:space:]]*$/d' "$TMP/out" | tr -d '\r'; }

c4_case() {
    _loop=$1; _url=$2; _want_st=$3; _want_rs=$4; _msg=$5
    call_cgi "$_url" "$_loop"
    _st=$(status_of); _rs=$(reason_of)
    if [ "$_st" != "$_want_st" ]; then
        say_fail "$_msg（Status=$_st，期望 $_want_st；reason=$_rs）"
        return 1
    fi
    if [ -n "$_want_rs" ] && [ "$_rs" != "$_want_rs" ]; then
        say_fail "$_msg（reason=$_rs，期望 $_want_rs）"
        return 1
    fi
    say_pass "$_msg（Status=$_st${_rs:+，reason=$_rs}）"
    return 0
}

c4_case 0 "http://127.0.0.1:$P_FIX/sub" 400 ssrf 'C209 开关关闭 + 回环字面量：按 ssrf 拒绝'
if c4_case 1 "http://127.0.0.1:$P_FIX/sub" 200 '' 'C210 开关开启 + 回环字面量：放行'; then
    if body_of | grep -q 'socks-port'; then
        say_pass 'C211 开关开启时正文完整透传'
    else
        say_fail "C211 放行后正文不符：$(body_of | head -1)"
    fi
else
    say_fail 'C211 正文断言未能执行（C210 未通过）'
fi
c4_case 1 "http://192.168.1.1:$P_FIX/sub" 400 ssrf 'C212 开关开启 + 私网字面量：仍按 ssrf 拒绝（放行范围不扩张）'
c4_case 1 "http://127.0.0.1:$P_FIX/r-int" 400 ssrf 'C213 开关开启 + 回环跳到私网：逐跳重解析后拒绝'
if [ "$IPV6_OK" = 1 ]; then
    c4_case 0 "http://[::1]:$P_FIX6/sub" 400 ssrf 'C214 开关关闭 + [::1]：按 ssrf 拒绝'
    c4_case 1 "http://[::1]:$P_FIX6/sub" 200 '' 'C215 开关开启 + [::1]：放行（放行集合含 ::1）'
else
    say_skip 'C214 本机未起 ::1 夹具，IPv6 双轨未运行'
    say_skip 'C215 本机未起 ::1 夹具，IPv6 双轨未运行'
fi

kill $PIDS 2>/dev/null
PIDS=''

# ── 4. P1-6：真实网络抓包 ────────────────────────────────────
if [ "${P1E_NET:-0}" != 1 ]; then
    say_skip 'P1-6（C216–C218）需 P1E_NET=1 在受控主机执行，默认跳过'
elif ! command -v tcpdump >/dev/null 2>&1; then
    say_skip 'P1-6 缺少 tcpdump，抓包未运行'
elif [ -z "$SUDO" ] && [ "$IS_ROOT" = 0 ]; then
    say_skip 'P1-6 需要 root 抓包，未运行'
else
    CAP=$TMP/cap.pcap
    URL='https://api.github.com/zen'

    # 期望集合取自被测脚本自己的解析链（DoH），不用系统解析器
    {
        extract ip6_bad
        extract doh_labels_ok
        extract doh_fetch
        extract ip_bad
        extract ssrf_host_bad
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
    } > "$TMP/lib_resolve.sh"

    WAN=$(ip -4 route show table main 2>/dev/null | awk '$1=="default"{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
    export WAN
    DOH_TMP=$TMP/r.body; DOH_HDR=$TMP/r.hdr; DOH_RC=$TMP/r.rc
    export DOH_TMP DOH_HDR DOH_RC
    DOH_JSON=jq; DOH_JSON_BIN=$(command -v jq); export DOH_JSON DOH_JSON_BIN
    DOH_IPS=''
    if [ -n "$WAN" ] && [ "$WAN" != lo ]; then
        ( . "$TMP/lib_resolve.sh"; resolve_host_all api.github.com 8 0 A 2>/dev/null ) > "$TMP/ips" 2>/dev/null
        DOH_IPS=$(sort -u "$TMP/ips" 2>/dev/null | tr '\n' ' ')
    fi
    printf 'INFO 订阅主机 DoH 解析结果：%s\n' "${DOH_IPS:-无}"

    $SUDO tcpdump -i any -s 0 -w "$CAP" 'udp port 53 or (tcp port 443 and tcp[tcpflags] & tcp-syn != 0)' >"$TMP/cap.log" 2>&1 &
    CAP_PID=$!
    PIDS="$PIDS $CAP_PID"
    sleep 2
    call_cgi "$URL" 0
    CGI_ST=$(status_of)
    CGI_RS=$(reason_of)
    sleep 1
    kill "$CAP_PID" 2>/dev/null
    wait "$CAP_PID" 2>/dev/null
    PIDS=''

    if [ ! -s "$CAP" ]; then
        say_fail "C216 抓包为空（CGI Status=$CGI_ST）"
    elif [ "$CGI_ST" != 200 ]; then
        # 抓包非空但拉取失败，说明这条链没走完，C217 / C218 的断言对象不存在
        say_fail "C216 CGI 未成功，链路不完整（Status=$CGI_ST${CGI_RS:+ reason=$CGI_RS}）"
    else
        say_pass "C216 抓包落盘 $(stat -c %s "$CAP") B，CGI Status=200"

        QNAME=$($SUDO tcpdump -r "$CAP" -nn 'udp port 53' 2>/dev/null |
            sed -n 's/.*[ ]A? \([^ ]*\)\..*/\1/p; s/.*AAAA? \([^ ]*\)\..*/\1/p' | sort -u | tr '\n' ' ')
        printf 'INFO 系统 DNS 查询名：%s\n' "${QNAME:-无}"
        # 主机自身会做反向解析与内部域名查询（CI runner 尤甚）；这些与订阅链路无关，
        # 不计入判定。订阅域名本身出现在任何一条查询里都直接失败。
        BAD_DNS=$(printf '%s\n' $QNAME |
            grep -v -E '^(dns\.alidns\.com|doh\.pub)$' |
            grep -v -E '\.(compute\.internal|githubapp\.com)$' |
            grep -v -E '\.(in-addr|ip6)\.arpa$' |
            grep -v '^$')
        case "$QNAME" in
            *api.github.com*) BAD_DNS="$BAD_DNS api.github.com" ;;
        esac
        if [ -n "$BAD_DNS" ]; then
            say_fail "C217 出现端点以外的系统 DNS 查询：$BAD_DNS"
        else
            say_pass 'C217 系统 DNS 只解析 DoH 端点，订阅域名未进系统解析器'
        fi

        SYN_DST=$($SUDO tcpdump -r "$CAP" -nn 'tcp port 443 and tcp[tcpflags] & tcp-syn != 0' 2>/dev/null |
            sed -n 's/.*> \([0-9][0-9.]*\)\.443:.*/\1/p' | sort -u | tr '\n' ' ')
        printf 'INFO 443 SYN 目标：%s\n' "${SYN_DST:-无}"
        EP_IPS=""
        for _epd in dns.alidns.com doh.pub; do
            EP_IPS="$EP_IPS $(getent ahostsv4 "$_epd" 2>/dev/null | awk '{print $1}')"
            EP_IPS="$EP_IPS $(nslookup "$_epd" 2>/dev/null | awk '/^[Aa]ddress[*: ]/ { a = $NF; if (a !~ /:/) print a }')"
        done
        EP_IPS=" $(printf '%s\n' $EP_IPS | sort -u | tr '\n' ' ') "
        UNEXPECTED=''
        for _ip in $SYN_DST; do
            case "$EP_IPS$DOH_IPS " in
                *" $_ip "*) ;;
                *) UNEXPECTED="$UNEXPECTED $_ip" ;;
            esac
        done
        HIT=0
        for _ip in $DOH_IPS; do
            case " $SYN_DST " in *" $_ip "*) HIT=1 ;; esac
        done
        if [ -n "$UNEXPECTED" ]; then
            say_fail "C218 出现集合外的 443 目标：$UNEXPECTED"
        elif [ "$HIT" = 0 ]; then
            say_fail "C218 未见订阅主机解析 IP 的 443 连接（SYN：$SYN_DST）"
        else
            say_pass 'C218 443 目标只落在 DoH 端点与订阅主机校验 IP 上'
        fi
    fi
fi

printf '合计 PASS=%d FAIL=%d SKIP=%d\n' "$T_PASS" "$T_FAIL" "$T_SKIP"
[ "$T_FAIL" -eq 0 ] || exit 1
exit 0
