#!/bin/sh
# 兼容性模拟回归：不依赖实体机，用假 PATH / 假 applet / 假 /proc 模拟精简 BusyBox。
#
# 场景：
#   A. 正常环境（timeout/unzip/readlink/stat/date -r 都可用）
#   B. iStoreOS 25.12.6 类环境：timeout / unzip 链接存在但 applet not found
#   C. 极简环境：timeout/stat/date -r/readlink -f/pgrep/pidof/unzip/setsid 都不可用
#   D. 超时看门狗：mihomo -t 卡住时 25 秒后被杀并返回 124
#
# 只验证被抽出来的生产函数，不改系统文件、不联网、不需要 root。
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mtun-compat.XXXXXX") || exit 1
REAL_PATH=$PATH
PASS=0
FAIL=0

cleanup() {
    rm -rf "$TMP" /tmp/mtun-xd.cfgtest 2>/dev/null
}
trap cleanup EXIT INT TERM

ok() { printf '  ✔ %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '  ✘ %s\n' "$1"; FAIL=$((FAIL + 1)); }
assert_eq() { [ "$2" = "$3" ] && ok "$1" || bad "$1（got=$2 want=$3）"; }

extract() { # extract <相对路径> <函数名> [输出名]
    _ex_out=${3:-$2}
    awk -v fn="$2" '
        $0 ~ "^" fn "\\(\\)[ ]*\\{" { f = 1 }
        f { print }
        f && /^}$/ { exit }
    ' "$ROOT/$1" > "$TMP/$_ex_out.fn"
    [ -s "$TMP/$_ex_out.fn" ] || { echo "FAIL: 抽不到 $2（$1）" >&2; exit 1; }
}

extract package/usr/sbin/mtun-xd sha_file
extract package/usr/sbin/mtun-xd unzip_usable
extract package/usr/sbin/mtun-xd file_mtime
extract package/usr/sbin/mtun-xd core_alive
extract package/usr/sbin/mtun-xd cfg_test
extract package/usr/sbin/mtun-xd cfg_get
extract package/usr/sbin/mtun-xd scrub_stream
extract generator/deploy/mihomo-apply run_cfg_validate
extract generator/deploy/mihomo-apply sha_of
extract generator/deploy/mihomo-sub doh_timeout
extract generator/deploy/mihomo-sub doh_ep_resolve4
extract generator/deploy/mihomo-sub jsonfilter_ok
extract generator/deploy/mihomo-sub jq_ok
extract install.sh setsid_usable
extract install.sh sha256_file
extract install.sh self_clean
extract install.sh lock_release
extract install.sh cleanup_install
extract generator/deploy/generator.sh tool_hash

cat "$TMP"/*.fn > "$TMP/functions.sh"

mkdir -p "$TMP/broken" "$TMP/work" "$TMP/hang" "$TMP/datebroken" \
         "$TMP/work-nof" "$TMP/work-broken" "$TMP/work-other" "$TMP/shabroken"
cat > "$TMP/broken/timeout" <<'EOF'
#!/bin/sh
echo 'timeout: applet not found' >&2
exit 127
EOF
cat > "$TMP/broken/unzip" <<'EOF'
#!/bin/sh
echo 'unzip: applet not found' >&2
exit 127
EOF
cat > "$TMP/broken/stat" <<'EOF'
#!/bin/sh
echo 'stat: applet not found' >&2
exit 127
EOF
cat > "$TMP/broken/setsid" <<'EOF'
#!/bin/sh
echo 'setsid: applet not found' >&2
exit 127
EOF
cat > "$TMP/hang/sleep" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$TMP/datebroken/date" <<'EOF'
#!/bin/sh
exit 1
EOF
cat > "$TMP/broken/pgrep" <<'EOF'
#!/bin/sh
echo 'pgrep: applet not found' >&2
exit 127
EOF
cat > "$TMP/broken/pidof" <<'EOF'
#!/bin/sh
echo 'pidof: applet not found' >&2
exit 127
EOF
cat > "$TMP/broken/sha256sum" <<'EOF'
#!/bin/sh
echo 'sha256sum: applet not found' >&2
exit 127
EOF
cat > "$TMP/broken/openssl" <<'EOF'
#!/bin/sh
echo 'openssl: applet not found' >&2
exit 127
EOF
cat > "$TMP/broken/nslookup" <<'EOF'
#!/bin/sh
echo 'nslookup: applet not found' >&2
exit 127
EOF
cat > "$TMP/broken/jsonfilter" <<'EOF'
#!/bin/sh
echo 'jsonfilter: applet not found' >&2
exit 127
EOF
cat > "$TMP/broken/jq" <<'EOF'
#!/bin/sh
echo 'jq: applet not found' >&2
exit 127
EOF
chmod +x "$TMP/broken/"* "$TMP/hang/"* "$TMP/datebroken/"*
cp "$TMP/broken/sha256sum" "$TMP/shabroken/sha256sum"
chmod +x "$TMP/shabroken/sha256sum"

# 正常/半正常替身
cat > "$TMP/work/timeout" <<'EOF'
#!/bin/sh
shift
exec "$@"
EOF
cat > "$TMP/work/unzip" <<'EOF'
#!/bin/sh
echo 'BusyBox v1 unzip usage'
exit 0
EOF
cat > "$TMP/work/setsid" <<'EOF'
#!/bin/sh
exec "$@"
EOF
cat > "$TMP/work/mihomo-ok" <<'EOF'
#!/bin/sh
echo 'config ok'
exit 0
EOF
cat > "$TMP/work/mihomo-bad" <<'EOF'
#!/bin/sh
echo 'yaml: bad rule'
exit 1
EOF
cat > "$TMP/work/mihomo-hang" <<'EOF'
#!/bin/sh
while :; do :; done
EOF
cat > "$TMP/work/openssl" <<'EOF'
#!/bin/sh
echo 'SHA2-256(stdin)= deadbeef'
exit 0
EOF
cat > "$TMP/work/getent" <<'EOF'
#!/bin/sh
echo '1.2.3.4 STREAM host.example'
exit 0
EOF
cat > "$TMP/work/jq" <<'EOF'
#!/bin/sh
cat >/dev/null 2>&1
exit 0
EOF
chmod +x "$TMP/work/"*

cat > "$TMP/work-nof/readlink" <<'EOF'
#!/bin/sh
if [ "$1" = '-f' ]; then exit 1; fi
printf '%s\n' "$TARGET"
EOF
cat > "$TMP/work-broken/readlink" <<'EOF'
#!/bin/sh
exit 1
EOF
cat > "$TMP/work-other/readlink" <<'EOF'
#!/bin/sh
printf '%s\n' '/other/mihomo'
EOF
chmod +x "$TMP/work-nof/readlink" "$TMP/work-broken/readlink" "$TMP/work-other/readlink"

run_with_path() { # run_with_path <extra-dir> <shell-snippet>
    PATH="$1:$REAL_PATH" sh -c ". '$TMP/functions.sh'; $2"
}

echo "== A. 正常环境 =="
(
    PATH="$TMP/work:$REAL_PATH" . "$TMP/functions.sh"
    BIN="$TMP/work/mihomo-ok"; BASE="$TMP/base"; CFG="$TMP/base/config.yaml"
    mkdir -p "$BASE"; : > "$CFG"
    cfg_test
) >/dev/null 2>&1
assert_eq 'cfg_test 正常 timeout 分支' "$?" 0
assert_eq 'unzip 可用时选 zip' "$(PATH="$TMP/work:$REAL_PATH" sh -c ". '$TMP/functions.sh'; unzip_usable; echo \$?")" 0

echo "== B. 25.12.6 类环境：timeout / unzip 坏 applet =="
cat > "$TMP/work/mihomo-ok2" <<'EOF'
#!/bin/sh
echo 'config ok'
exit 0
EOF
chmod +x "$TMP/work/mihomo-ok2"
(
    PATH="$TMP/broken:$REAL_PATH" . "$TMP/functions.sh"
    BIN="$TMP/work/mihomo-ok2"; BASE="$TMP/base"; CFG="$TMP/base/config.yaml"
    cfg_test
) >/dev/null 2>&1
assert_eq 'cfg_test 在 timeout applet 缺失时走看门狗' "$?" 0
assert_eq 'cfg_test 的配置输出有效' "$(cat /tmp/mtun-xd.cfgtest 2>/dev/null)" 'config ok'

assert_eq 'unzip 坏 applet 被判不可用' \
    "$(PATH="$TMP/broken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; unzip_usable; echo \$?")" 1

(
    PATH="$TMP/broken:$REAL_PATH" . "$TMP/functions.sh"
    TBIN="$TMP/work/mihomo-ok2"; BASE="$TMP/base"; tmp="$TMP/base/config.yaml"; CFG_TEST="$TMP/apply.test"
    : > "$tmp"; run_cfg_validate
) >/dev/null 2>&1
assert_eq 'run_cfg_validate 在 timeout 缺失时走看门狗' "$?" 0
assert_eq 'run_cfg_validate 输出有效' "$(cat "$TMP/apply.test" 2>/dev/null)" 'config ok'

assert_eq 'doh_timeout 在 timeout 缺失时回退' \
    "$(PATH="$TMP/broken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; doh_timeout 1 sh -c 'echo doh-ran' >/dev/null; echo \$?")" 0

echo "== C. 极简环境：缺 stat/date -r/readlink -f/pgrep/pidof/sha256sum/setsid =="
cat > "$TMP/work/readlink-broken" <<'EOF'
#!/bin/sh
exit 1
EOF
cat > "$TMP/work/readlink-nof" <<'EOF'
#!/bin/sh
if [ "$1" = '-f' ]; then exit 1; fi
printf '%s\n' "$TARGET"
EOF
cat > "$TMP/work/readlink-ok" <<'EOF'
#!/bin/sh
printf '%s\n' "$TARGET"
EOF
cat > "$TMP/work/setsid-ok" <<'EOF'
#!/bin/sh
exec "$@"
EOF
chmod +x "$TMP/work/readlink-"* "$TMP/work/setsid-ok"
cp "$TMP/work/readlink-ok" "$TMP/work/readlink"

[ -f "$TMP/stat-test" ] || : > "$TMP/stat-test"
assert_eq 'file_mtime 在 stat 坏时回退 date -r' \
    "$(PATH="$TMP/broken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; file_mtime '$TMP/stat-test'" | grep -Ec '^[0-9]{9,}$')" 1
assert_eq 'file_mtime 在 stat/date -r 都坏时返回 0' \
    "$(PATH="$TMP/datebroken:$TMP/broken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; file_mtime '$TMP/stat-test'")" 0

assert_eq 'setsid 坏 applet 被判不可用' \
    "$(PATH="$TMP/broken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; setsid_usable; echo \$?")" 1
assert_eq 'setsid 可用时返回 0' \
    "$(PATH="$TMP/work:$REAL_PATH" sh -c ". '$TMP/functions.sh'; setsid_usable; echo \$?")" 0

assert_eq 'sha_file 在 sha256sum 坏时回退 openssl' \
    "$(PATH="$TMP/shabroken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; PATH='$TMP/shabroken:$TMP/work:$REAL_PATH'; sha_file '$TMP/stat-test'")" 'deadbeef'
assert_eq 'sha_file 两者都坏时返回非 0' \
    "$(PATH="$TMP/broken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; sha_file '$TMP/stat-test' >/dev/null 2>&1; echo \$?")" 1
assert_eq 'sha_of 在 sha256sum 坏时回退 openssl' \
    "$(PATH="$TMP/shabroken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; PATH='$TMP/shabroken:$TMP/work:$REAL_PATH'; sha_of 'hello'")" 'deadbeef'
assert_eq 'sha256_file 在 sha256sum 坏时回退 openssl' \
    "$(PATH="$TMP/shabroken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; PATH='$TMP/shabroken:$TMP/work:$REAL_PATH'; sha256_file '$TMP/stat-test'")" 'deadbeef'
assert_eq 'tool_hash 在 sha256sum 坏时回退 openssl' \
    "$(PATH="$TMP/shabroken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; PATH='$TMP/shabroken:$TMP/work:$REAL_PATH'; tool_hash 'hello'")" 'deadbeef'

# 假 /proc：没有 pgrep/pidof，靠扫描 cmdline；readlink 也分别测试
PROC="$TMP/proc"
mkdir -p "$PROC/123"
BIN="$TMP/base/fake-mihomo"
BASE="$TMP/base"; CFG="$TMP/base/config.yaml"; BIN_REAL="$BIN"
mkdir -p "$BASE"; : > "$CFG"
printf '%s\0-d\0%s\0' "$BIN" "$BASE" > "$PROC/123/cmdline"
export MTUN_XD_PROC="$PROC" BIN BIN_REAL BASE CFG TARGET="$BIN"

assert_eq 'core_alive 无 pgrep/pidof 时扫描 /proc' \
    "$(PATH="$TMP/broken:$TMP/work:$REAL_PATH" sh -c ". '$TMP/functions.sh'; core_alive; echo \$?")" 0
assert_eq 'core_alive 在 readlink -f 不支持时回退普通 readlink' \
    "$(PATH="$TMP/broken:$TMP/work-nof:$REAL_PATH" sh -c ". '$TMP/functions.sh'; core_alive; echo \$?")" 0
assert_eq 'core_alive 在 readlink 完全不可用时仍按 cmdline 判活' \
    "$(PATH="$TMP/broken:$TMP/work-broken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; core_alive; echo \$?")" 0
assert_eq 'core_alive 可排除别的 exe' \
    "$(PATH="$TMP/broken:$TMP/work-other:$REAL_PATH" sh -c ". '$TMP/functions.sh'; core_alive; echo \$?")" 1

printf '%s\0-t\0-d\0%s\0' "$BIN" "$BASE" > "$PROC/123/cmdline"
assert_eq 'core_alive 排除 -t 校验进程' \
    "$(PATH="$TMP/broken:$TMP/work:$REAL_PATH" sh -c ". '$TMP/functions.sh'; core_alive; echo \$?")" 1
printf '%s\0' "$BIN" > "$PROC/123/cmdline"
assert_eq 'core_alive 排除无 -d/-f 的进程' \
    "$(PATH="$TMP/broken:$TMP/work:$REAL_PATH" sh -c ". '$TMP/functions.sh'; core_alive; echo \$?")" 1

echo "== D. 看门狗与 DoH 回退 =="
# 让 sleep 立即返回，把 25 秒看门狗压缩成瞬间循环；mihomo 忙等，最后应被 kill 并返回 124
(
    PATH="$TMP/hang:$TMP/broken:$REAL_PATH" . "$TMP/functions.sh"
    BIN="$TMP/work/mihomo-hang"; BASE="$TMP/base"; CFG="$TMP/base/config.yaml"
    cfg_test
) >/dev/null 2>&1
assert_eq 'cfg_test 超时返回 124' "$?" 124

assert_eq 'DoH 在 nslookup 坏时回退 getent' \
    "$(PATH="$TMP/broken:$TMP/work:$REAL_PATH" sh -c ". '$TMP/functions.sh'; doh_ep_resolve4 host.example")" '1.2.3.4'
assert_eq 'jsonfilter 坏 applet 被判不可用' \
    "$(PATH="$TMP/broken:$REAL_PATH" sh -c ". '$TMP/functions.sh'; jsonfilter_ok '$TMP/broken/jsonfilter'; echo \$?")" 1
assert_eq 'jq 可用时返回 0' \
    "$(PATH="$TMP/work:$REAL_PATH" sh -c ". '$TMP/functions.sh'; jq_ok '$TMP/work/jq'; echo \$?")" 0

echo "== E. 安装脚本成功后自删 =="
if [ ! -e /tmp/mtun-xd-install.sh ] && [ ! -e /tmp/mtun-xd.install.sh ]; then
    : > /tmp/mtun-xd-install.sh
    sh -c ". '$TMP/functions.sh'; self_clean" /tmp/mtun-xd-install.sh
    [ ! -e /tmp/mtun-xd-install.sh ] && ok 'self_clean 删除 /tmp/mtun-xd-install.sh' \
        || bad 'self_clean 未删除 /tmp/mtun-xd-install.sh'
    : > /tmp/mtun-xd-install.sh
    sh -c ". '$TMP/functions.sh'; TMP=''; MARK_OWNED=0; LOCKED=0; INSTALL_OK=0; cleanup_install" /tmp/mtun-xd-install.sh
    [ -f /tmp/mtun-xd-install.sh ] && ok '安装失败（INSTALL_OK=0）保留入口脚本' \
        || bad '安装失败却删掉了入口脚本'
    sh -c ". '$TMP/functions.sh'; TMP=''; MARK_OWNED=0; LOCKED=0; INSTALL_OK=1; cleanup_install" /tmp/mtun-xd-install.sh
    [ ! -e /tmp/mtun-xd-install.sh ] && ok '安装成功（INSTALL_OK=1）自删入口脚本' \
        || bad '安装成功没有自删入口脚本'
    : > /tmp/mtun-xd.install.sh
    sh -c ". '$TMP/functions.sh'; self_clean" /tmp/mtun-xd.install.sh
    [ ! -e /tmp/mtun-xd.install.sh ] && ok 'self_clean 删除 /tmp/mtun-xd.install.sh' \
        || bad 'self_clean 未删除 /tmp/mtun-xd.install.sh'
else
    echo '  - SKIP：/tmp 已有安装脚本，跳过自删实测'
fi
: > "$TMP/keep-install.sh"
sh -c ". '$TMP/functions.sh'; self_clean" "$TMP/keep-install.sh"
[ -f "$TMP/keep-install.sh" ] && ok 'self_clean 不碰未知路径' \
    || bad 'self_clean 误删了未知路径'

echo "== F. cfg_get YAML 单行标量、转义与 scrub_stream / api_secret =="
assert_cfg() {
    printf '%s\n' "$2" > "$TMP/cfg-case.yaml"
    _cfg_got=$(CFG="$TMP/cfg-case.yaml" sh -c ". '$TMP/functions.sh'; cfg_get '$3'")
    assert_eq "$1" "$_cfg_got" "$4"
}
assert_cfg 'cfg_get 不带引号标量' 'secret: abc123' secret 'abc123'
assert_cfg 'cfg_get 不带引号保留内部空格' 'secret: abc def' secret 'abc def'
assert_cfg 'cfg_get 不带引号多空格与注释' 'secret: abc  def  # comment' secret 'abc  def'
assert_cfg 'cfg_get 不带引号遇空白注释截断' 'secret: abc # trailing' secret 'abc'
assert_cfg 'cfg_get 不带引号保留 #hash' 'secret: abc#hash' secret 'abc#hash'
assert_cfg 'cfg_get 不带引号保留 #hash 后注释' 'secret: abc#hash # comment' secret 'abc#hash'
assert_cfg 'cfg_get 双引号含空格' 'secret: "abc def"' secret 'abc def'
assert_cfg 'cfg_get 单引号含空格' "secret: 'abc def'" secret 'abc def'
assert_cfg 'cfg_get 双引号解码反斜杠' 'secret: "abc\\def"' secret 'abc\def'
assert_cfg 'cfg_get 双引号解码转义引号' 'secret: "abc\"def"' secret 'abc"def'
assert_cfg 'cfg_get 单引号解码双单引号' "secret: 'abc''def'" secret "abc'def"
assert_cfg 'cfg_get 双引号未闭合返回空' 'secret: "abc' secret ''
assert_cfg 'cfg_get 单引号未闭合返回空' "secret: 'abc" secret ''
assert_cfg 'cfg_get 块标量 | 返回空' 'secret: |' secret ''
assert_cfg 'cfg_get 块标量 > 返回空' 'secret: >' secret ''
assert_cfg 'cfg_get 双引号解码 \x41' 'secret: "\x41"' secret 'A'
assert_cfg 'cfg_get 双引号解码 \u 中文' 'secret: "\u4e2d\u6587"' secret '中文'
assert_cfg 'cfg_get 双引号解码 \U emoji' 'secret: "\U0001F600"' secret '😀'
assert_cfg 'cfg_get 双引号解码制表符' 'secret: "a\tb"' secret "$(printf 'a\tb')"
assert_cfg 'cfg_get 双引号解码换行' 'secret: "ab\ncd"' secret "$(printf 'ab\ncd')"
assert_cfg 'cfg_get 双引号解码转义空格' 'secret: "a\ b"' secret 'a b'
assert_cfg 'cfg_get 双引号解码转义斜杠' 'secret: "a\/b"' secret 'a/b'
assert_cfg 'cfg_get 双引号解码控制转义' 'secret: "\a\b\v\f\r\e"' secret "$(printf '\007\010\013\014\015\033')"
assert_cfg 'cfg_get 双引号解码 Unicode 标点转义' 'secret: "\N\_\L\P"' secret "$(printf '\302\205\302\240\342\200\250\342\200\251')"
assert_cfg 'cfg_get 双引号非法转义返回空' 'secret: "a\q"' secret ''
assert_cfg 'cfg_get 双引号非法代理码点返回空' 'secret: "\uD800"' secret ''
assert_cfg 'cfg_get 双引号 NUL 转义返回空' 'secret: "a\0b"' secret ''
assert_cfg 'cfg_get 双引号越界码点返回空' 'secret: "\U00110000"' secret ''
_cfg_got=$(CFG="$TMP/no-such-config.yaml" sh -c ". '$TMP/functions.sh'; cfg_get secret")
assert_eq 'cfg_get 配置文件缺失返回空' "$_cfg_got" ''
assert_cfg 'cfg_get 无匹配返回空' 'other: x' secret ''

assert_scrub() {
    printf '%s\n' "$2" > "$TMP/scrub.yaml"
    printf '%s\n' "$3" > "$TMP/scrub-toolpass"
    _scrub_got=$(SCRUB_INPUT="$4" CFG="$TMP/scrub.yaml" TOOLFILE="$TMP/scrub-toolpass" \
        sh -c ". '$TMP/functions.sh'; printf '%s\n' \"\$SCRUB_INPUT\" | scrub_stream")
    assert_eq "$1" "$_scrub_got" "$5"
}
assert_scrub 'scrub_stream 脱敏反斜杠 secret' 'secret: "abc\\def"' 'tool pw' \
    'got abc\def and tool pw here' 'got *** and *** here'
assert_scrub 'scrub_stream 脱敏引号 secret' 'secret: "abc\"def"' 'tool pw' \
    'got abc"def and tool pw here' 'got *** and *** here'
assert_scrub 'scrub_stream secret 为空只脱敏工具密码' 'secret: ""' 'tool pw' \
    'keep tool pw and x' 'keep *** and x'
assert_scrub 'scrub_stream 工具密码为空只脱敏 secret' 'secret: "alpha beta"' '' \
    'secret alpha beta and tool' 'secret *** and tool'
assert_scrub 'scrub_stream 两者为空原样直通' 'secret: ""' '' 'a b c' 'a b c'
assert_scrub 'scrub_stream 同位置取较长匹配' 'secret: "abc"' 'abcdef' 'abcdef end' '*** end'

printf '%s\n' 'secret: "ab\ncd"' > "$TMP/scrub.yaml"
printf '%s\n' 'tool pw' > "$TMP/scrub-toolpass"
_scrub_got=$(printf 'head ab\ncd tail\n' | CFG="$TMP/scrub.yaml" TOOLFILE="$TMP/scrub-toolpass" \
    sh -c ". '$TMP/functions.sh'; scrub_stream")
assert_eq 'scrub_stream 跨两行日志脱敏 secret' "$_scrub_got" 'head *** tail'

printf '%s\n' 'secret: "unused"' > "$TMP/scrub.yaml"
printf 'tool\npw\n' > "$TMP/scrub-toolpass"
_scrub_got=$(printf 'head tool\npw tail\n' | CFG="$TMP/scrub.yaml" TOOLFILE="$TMP/scrub-toolpass" \
    sh -c ". '$TMP/functions.sh'; scrub_stream")
assert_eq 'scrub_stream 跨两行日志脱敏工具密码' "$_scrub_got" 'head *** tail'

# ⚠️ LC_ALL=C awk 按字节缓冲；直接按 limit 字节写盘会把「台」等 UTF-8 从中间截断，
#    页面轮询流式日志时显示成「→ 控制�」。只能写安全前缀里的完整行。
printf '%s\n' 'secret: "unused"' > "$TMP/scrub.yaml"
printf '%s' 'abc123456789' > "$TMP/scrub-toolpass"
rm -f "$TMP/scrub-stream.bin" "$TMP/scrub-stream.sent"
( printf '→ 控制台：升级\n'; : > "$TMP/scrub-stream.sent"; sleep 2; printf '▶ 安装 mtun-xd\n' ) \
    | CFG="$TMP/scrub.yaml" TOOLFILE="$TMP/scrub-toolpass" \
      sh -c ". '$TMP/functions.sh'; scrub_stream" > "$TMP/scrub-stream.bin" 2>&1 &
_scrub_pid=$!
_wait=0
while [ ! -f "$TMP/scrub-stream.sent" ] && [ "$_wait" -lt 100 ]; do
    sleep 0.05
    _wait=$((_wait + 1))
done
sleep 0.4
if [ -s "$TMP/scrub-stream.bin" ]; then
    bad 'scrub_stream 流式输出把 UTF-8 字符从中间截断'
else
    ok 'scrub_stream 只写完整行，不输出半截 UTF-8'
fi
wait "$_scrub_pid"
_scrub_stream_out=$(cat "$TMP/scrub-stream.bin")
assert_eq 'scrub_stream 流式日志最终内容完整' "$_scrub_stream_out" \
    "$(printf '→ 控制台：升级\n▶ 安装 mtun-xd')"

extract generator/deploy/mihomo-apply api_secret api_secret_apply
extract generator/deploy/mihomo-sub api_secret api_secret_sub
assert_api_secret() {
    printf '%s\n' "$3" > "$TMP/api-secret.yaml"
    if [ "$2" = apply ]; then
        _api_fn="$TMP/api_secret_apply.fn"
    else
        _api_fn="$TMP/api_secret_sub.fn"
    fi
    _api_got=$(CONFIG="$TMP/api-secret.yaml" sh -c ". '$_api_fn'; api_secret")
    assert_eq "$1" "$_api_got" "$4"
}
assert_api_secret 'mihomo-apply api_secret 双引号反斜杠' apply 'secret: "abc\\def"' 'abc\def'
assert_api_secret 'mihomo-apply api_secret 含空格' apply 'secret: "abc def"' 'abc def'
assert_api_secret 'mihomo-apply api_secret Unicode 转义' apply 'secret: "\u4e2d\u6587"' '中文'
assert_api_secret 'mihomo-sub api_secret 双引号反斜杠' sub 'secret: "abc\\def"' 'abc\def'
assert_api_secret 'mihomo-sub api_secret 含空格' sub 'secret: "abc def"' 'abc def'
assert_api_secret 'mihomo-sub api_secret Unicode 转义' sub 'secret: "\u4e2d\u6587"' '中文'

echo ""
if [ "$FAIL" -gt 0 ]; then
    echo "✘ 兼容模拟回归失败：$FAIL 项（通过 $PASS 项）"
    exit 1
fi
echo "✔ 兼容模拟回归通过（$PASS 项）"
