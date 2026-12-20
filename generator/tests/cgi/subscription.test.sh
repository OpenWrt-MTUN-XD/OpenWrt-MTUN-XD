#!/bin/sh
# mihomo-sub CGI 回归测试：直接构造 CGI 环境变量，不依赖 uhttpd。
#
# 覆盖：认证（面板 secret / 工具密码）、secret 缺失、错误凭据、3.9/4.1 MiB、重定向到 ftp、SSRF、超时。
# 本地 HTTP 服务通过 127.0.0.1 字面量访问：T1 之后只有 direct 通道，
# 回环目标靠 C4 开关放行，且只认 127.0.0.1 / ::1 两个字面量。
set -u
# 测试专用旁路：生产默认 0，回环目标一律按内网拒绝。
export MIHOMO_SUB_ALLOW_LOOPBACK=1

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
CGI="$ROOT/generator/deploy/mihomo-sub"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mihomo-sub-test.XXXXXX") || exit 1
SERVER_PID=''
PORT=''

cleanup() {
    [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
    wait "$SERVER_PID" 2>/dev/null || true
    sleep 0.1
    rm -rf "$TMP"
}
trap cleanup EXIT INT TERM

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

status_of() { sed -n 's/^Status: //p' "$1" | head -1 | tr -d '\r'; }
reason_of() { sed -n 's/^X-Sub-Reason: //p' "$1" | head -1 | tr -d '\r'; }
body_of() { sed '1,/^[[:space:]]*$/d' "$1" | tr -d '\r'; }

assert_status() {
    got=$(status_of "$TMP/out")
    [ "$got" = "$1" ] || fail "status: got [$got], want [$1]"
}
assert_reason() {
    got=$(reason_of "$TMP/out")
    [ "$got" = "$1" ] || fail "reason: got [$got], want [$1]"
}
call_cgi() {
    cfg=$1
    auth=$2
    url=$3
    route=${4:-direct}
    loopback=${5:-1}
    len=$(printf '%s' "$url" | wc -c | tr -d ' ')
    printf '%s' "$url" | env \
        REQUEST_METHOD=POST \
        CONTENT_LENGTH="$len" \
        HTTP_AUTHORIZATION="$auth" \
        HTTP_HOST=router.example \
        HTTP_X_SUB_ROUTE="$route" \
        MIHOMO_SUB_ALLOW_LOOPBACK="$loopback" \
        MIHOMO_SUB_CONFIG="$cfg" \
        MIHOMO_SUB_TOOLFILE="$TMP/toolpass" \
        sh "$CGI" > "$TMP/out"
}

# 真实 uhttpd 不传自定义头，走 query。
call_cgi_query() {
    cfg=$1
    auth=$2
    url=$3
    route=${4:-direct}
    len=$(printf '%s' "$url" | wc -c | tr -d ' ')
    printf '%s' "$url" | env \
        REQUEST_METHOD=POST \
        CONTENT_LENGTH="$len" \
        HTTP_AUTHORIZATION="$auth" \
        HTTP_HOST=router.example \
        QUERY_STRING="route=$route" \
        MIHOMO_SUB_ALLOW_LOOPBACK=1 \
        MIHOMO_SUB_CONFIG="$cfg" \
        MIHOMO_SUB_TOOLFILE="$TMP/toolpass" \
        sh "$CGI" > "$TMP/out"
}

printf 'secret: "test-secret"\n' > "$TMP/config-good"
printf 'secret: ""\n' > "$TMP/config-empty"
printf 'tool-secret\n' > "$TMP/toolpass"
HOST='127.0.0.1'
PY=${PYTHON:-python3}

# 本地 HTTP 服务
cat > "$TMP/server.py" <<'PY'
import http.server, os, sys, time

root, port = sys.argv[1], int(sys.argv[2])

class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a):
        pass
    def do_GET(self):
        if self.path.startswith('/ping'):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b'ok')
            return
        if self.path.startswith('/slow'):
            time.sleep(40)
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b'slow')
            return
        if self.path.startswith('/html'):
            self.send_response(200)
            self.send_header('Content-Type', 'text/html')
            self.end_headers()
            self.wfile.write(b'<!doctype html><html>login</html>')
            return
        if self.path.startswith('/403'):
            self.send_response(403)
            self.end_headers()
            self.wfile.write(b'forbidden')
            return
        if self.path.startswith('/redirect'):
            self.send_response(302)
            self.send_header('Location', 'ftp://example.com/x')
            self.end_headers()
            return
        if self.path.startswith('/normal2'):
            self.send_response(200)
            self.send_header('Content-Type', 'text/plain')
            self.end_headers()
            self.wfile.write(b'sub-content-2')
            return
        if self.path.startswith('/r-rel'):
            self.send_response(302)
            self.send_header('Location', '/normal2')
            self.end_headers()
            return
        if self.path.startswith('/r-abs'):
            self.send_response(302)
            self.send_header('Location', 'http://%s/normal2' % self.headers.get('Host', ''))
            self.end_headers()
            return
        if self.path.startswith('/r-proto'):
            self.send_response(302)
            self.send_header('Location', '//%s/normal2' % self.headers.get('Host', ''))
            self.end_headers()
            return
        if self.path.startswith('/r-int'):
            self.send_response(302)
            self.send_header('Location', 'http://192.168.1.1/x')
            self.end_headers()
            return
        if self.path.startswith('/r-userinfo-int'):
            self.send_response(302)
            self.send_header('Location', 'http://x@192.168.1.1/x')
            self.end_headers()
            return
        if self.path.startswith('/r-userinfo'):
            self.send_response(302)
            self.send_header('Location', 'http://x@127.0.0.1:%d/normal2' % port)
            self.end_headers()
            return
        if self.path.startswith('/r-loop'):
            self.send_response(302)
            self.send_header('Location', '/r-loop')
            self.end_headers()
            return
        if self.path.startswith('/r-file'):
            self.send_response(302)
            self.send_header('Location', 'file:///etc/passwd')
            self.end_headers()
            return
        if self.path.startswith('/r-ftp'):
            self.send_response(302)
            self.send_header('Location', 'ftp://example.com/x')
            self.end_headers()
            return
        if self.path.startswith('/r-noloc'):
            self.send_response(302)
            self.end_headers()
            return
        return super().do_GET()

os.chdir(root)
http.server.ThreadingHTTPServer(('127.0.0.1', port), H).serve_forever()
PY

mkdir -p "$TMP/www"
"$PY" - <<'PY' > "$TMP/port"
import socket
s = socket.socket()
s.bind(('127.0.0.1', 0))
print(s.getsockname()[1])
s.close()
PY
PORT=$(tr -d '\r\n' < "$TMP/port")
dd if=/dev/zero of="$TMP/www/normal" bs=1024 count=3990 2>/dev/null
dd if=/dev/zero of="$TMP/www/large" bs=1024 count=4200 2>/dev/null
"$PY" "$TMP/server.py" "$TMP/www" "$PORT" >"$TMP/server.log" 2>&1 &
SERVER_PID=$!

# 等端口起来；最多 5 秒
i=0
while [ "$i" -lt 50 ]; do
    if curl -fsS -m 1 "http://$HOST:$PORT/ping" >/dev/null 2>&1; then break; fi
    i=$((i + 1))
    sleep 0.1
done
[ "$i" -lt 50 ] || fail "test HTTP server did not start"

BASE="http://$HOST:$PORT"

# 1. 无 Authorization
call_cgi "$TMP/config-good" '' "$BASE/normal" direct
assert_status '401 Unauthorized'
assert_reason 'no-auth'

# 2. secret 为空
call_cgi "$TMP/config-empty" 'Bearer x' "$BASE/normal" direct
assert_status '403 Forbidden'
assert_reason 'no-secret'

# 3. secret 错误
call_cgi "$TMP/config-good" 'Bearer bad' "$BASE/normal" direct
assert_status '403 Forbidden'
assert_reason 'bad-secret'

# 3b. 只持工具密码的外部访客也能拉取订阅
call_cgi "$TMP/config-good" 'Bearer tool-secret' "$BASE/normal" direct
assert_status '200 OK'

# 3c. 错误的工具密码仍被拒绝
call_cgi "$TMP/config-good" 'Bearer wrong-tool' "$BASE/normal" direct
assert_status '403 Forbidden'
assert_reason 'bad-secret'

# 4. SSRF（C4 关闭时，回环目标仍按内网拒绝）
call_cgi "$TMP/config-good" 'Bearer test-secret' "http://127.0.0.1:$PORT/normal" direct 0
assert_status '400 Bad Request'
assert_reason 'ssrf'

# 5. 3.9 MiB，经 direct + C4 回环夹具
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/normal" direct
assert_status '200 OK'
[ "$(sed -n 's/^X-Sub-Upstream: //p' "$TMP/out" | tr -d '\r')" = '200' ] || fail 'missing upstream 200'

# 6. 4.1 MiB + 临时文件清理
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/large" direct
assert_status '413 Payload Too Large'
if find /tmp -maxdepth 1 \( -name 'mihomo-sub.*' -o -name 'mihomo-sub-err.*' \) | grep -q .; then
    fail 'mihomo-sub temp files remain after 413'
fi

# 7. 302 到 ftp
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/redirect" direct
status=$(status_of "$TMP/out")
[ "$status" = '502 Bad Gateway' ] || [ "$status" = '400 Bad Request' ] || fail "ftp redirect status: $status"
body_of "$TMP/out" | grep -q '只允许 http/https' || { echo "redirect_status=$(status_of "$TMP/out")" >&2; body_of "$TMP/out" | head -c 300 >&2; echo >&2; fail 'ftp redirect body lacks protocol message'; }

# 8. 服务器 sleep 40s，CGI 总超时 25s
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/slow" direct
assert_status '504 Gateway Timeout'
assert_reason 'timeout'

# 9. route=tun 已按 T1 停用：409 proxy-disabled（query 形式，模拟 uhttpd）
call_cgi_query "$TMP/config-good" 'Bearer test-secret' "$BASE/normal" tun
assert_status '409 Conflict'
assert_reason 'proxy-disabled'

# 9b. route=proxy 但没有 TUN 分流网卡：409 proxy-unavailable
call_cgi_query "$TMP/config-good" 'Bearer test-secret' "$BASE/normal" proxy
assert_status '409 Conflict'
assert_reason 'proxy-unavailable'

# 10. direct 且解析不到 → 502 / dns-fail（解析失败一律 fail-closed）
call_cgi "$TMP/config-good" 'Bearer test-secret' 'http://no-such-host.invalid/' direct 1
assert_status '502 Bad Gateway'
assert_reason 'dns-fail'

# 11. 四段域名不得落入 ssrf
call_cgi "$TMP/config-good" 'Bearer test-secret' 'https://sub.example.co.uk/x' direct
[ "$(reason_of "$TMP/out")" != 'ssrf' ] || fail 'four-segment domain incorrectly marked ssrf'

# 12. 上游 403 必须映射为 forbidden
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/403" direct
assert_status '502 Bad Gateway'
assert_reason 'forbidden'

# 13. 网页内容不能当订阅
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/html" direct
assert_status '502 Bad Gateway'
assert_reason 'html'

# 14. 相对路径 302：跟随成功
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-rel" direct
assert_status '200 OK'
body_of "$TMP/out" | grep -q 'sub-content-2' || fail 'relative redirect body mismatch'

# 15. 绝对地址 302：跟随成功
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-abs" direct
assert_status '200 OK'
body_of "$TMP/out" | grep -q 'sub-content-2' || fail 'absolute redirect body mismatch'

# 16. 协议相对（//host/path）302：跟随成功
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-proto" direct
assert_status '200 OK'
body_of "$TMP/out" | grep -q 'sub-content-2' || fail 'protocol-relative redirect body mismatch'

# 17. 302 跳内网地址必须被拒
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-int" direct
assert_status '400 Bad Request'
assert_reason 'ssrf'

# 18a. 302 带 userinfo：凭据段先丢弃，主机取 @ 之后那段。回环字面量在 C4 放行时正常跟随
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-userinfo" direct
assert_status '200 OK'
body_of "$TMP/out" | grep -q 'sub-content-2' || fail 'userinfo redirect body mismatch'

# 18b. userinfo 不得成为绕过内网判定的手段
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-userinfo-int" direct
assert_status '400 Bad Request'
assert_reason 'ssrf'

# 19. 超过 3 次跳转必须被拒
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-loop" direct
assert_status '502 Bad Gateway'
assert_reason 'redir'

# 20. 302 到 file:/ 必须被拒
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-file" direct
assert_status '400 Bad Request'
assert_reason 'redir'

# 21. 302 缺 Location 必须被拒
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-noloc" direct
assert_status '502 Bad Gateway'
assert_reason 'redir'

# 22. 302 到 ftp 必须被拒（逐跳判定，不靠 curl 的 --proto-redir）
call_cgi "$TMP/config-good" 'Bearer test-secret' "$BASE/r-ftp" direct
assert_status '400 Bad Request'
assert_reason 'redir'

echo "✔ subscription CGI tests passed"
