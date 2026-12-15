#!/bin/sh
# 测试环境自检（只读，不改文件、不联网、不启动服务）。
# 用法：sh tools/check-test-env.sh
# 只说明当前机器能跑哪些测试、缺什么；退出码固定 0，便于随时运行。
# 失败原因分三类：缺命令 / 缺权限 / 需要受控网络。

PASS=0
MISS=0
NOTE=0

ok()   { PASS=$((PASS + 1)); printf '  ✔ %s\n' "$1"; }
miss() { MISS=$((MISS + 1)); printf '  ✘ %s\n' "$1"; }
note() { NOTE=$((NOTE + 1)); printf '  · %s\n' "$1"; }

have() { command -v "$1" >/dev/null 2>&1; }

printf 'MTUN-XD 测试环境自检\n'
printf '\n[基础工具]\n'
for c in sh tar curl; do
    if have "$c"; then ok "$c：$(command -v "$c")"; else miss "$c：未找到"; fi
done
if have python3; then
    if python3 -c 'import sys' >/dev/null 2>&1; then
        ok "python3：$(command -v python3)"
    else
        miss "python3 不可执行（常见于 WindowsApps 占位；设置 PYTHON=<真实解释器> 或改用 WSL/Linux）"
    fi
else
    miss "python3：未找到"
fi
if have bun; then ok "bun：$(command -v bun)"; else miss "bun：未找到（generator 单测无法运行）"; fi
if have node; then ok "node：$(command -v node)"; else miss "node：未找到（worker / 文档检查无法运行）"; fi

printf '\n[DoH 校验测试：tests/test_p1_doh_validate.sh]\n'
if have jsonfilter; then
    ok "jsonfilter：$(command -v jsonfilter)（OpenWrt 路径可用）"
elif have jq; then
    ok "jq：$(command -v jq)"
else
    miss "缺 jq / jsonfilter：P1 DoH 响应校验测试会整体 SKIP（缺 jq 是本机环境原因，不是代码失败）"
    note "OpenWrt 自带 jsonfilter；Debian/Ubuntu 可 apt install jq；Windows 建议 WSL/Linux 或安装 jq"
fi

printf '\n[P1E 证书与回环测试：tests/test_p1e_c4_tls.sh]\n'
for c in openssl curl python3; do
    if have "$c"; then ok "$c"; else miss "$c：缺少时 P1-7 / 回环夹具会 SKIP"; fi
done
if have openssl; then
    note "openssl 版本：$(openssl version 2>/dev/null | head -1)"
fi
if [ "$(id -u)" = 0 ]; then
    ok "root：C201 临时 CA 用例可运行"
elif have sudo && sudo -n true 2>/dev/null; then
    ok "sudo -n：C201 临时 CA 用例可运行"
else
    note "非 root 且无免密 sudo：C201（正常 CA 证书）会 SKIP；C202–C204 仍可运行"
fi
if [ "${P1E_NET:-0}" = 1 ]; then
    ok "P1E_NET=1：P1-6 抓包用例已开启"
else
    note "P1E_NET!=1：P1-6 抓包用例默认 SKIP（需要受控网络、root/tcpdump）"
fi
if have tcpdump; then ok "tcpdump"; else note "tcpdump：P1E_NET=1 时抓包需要"; fi

printf '\n[内核判活测试：tests/test_core_alive.sh]\n'
if have pgrep; then ok "pgrep：$(command -v pgrep)"; else miss "缺 pgrep：test_core_alive.sh 会 SKIP"; fi

printf '\n[结果]\n'
printf '  通过=%d  缺失=%d  提示=%d\n' "$PASS" "$MISS" "$NOTE"
printf '  说明：缺失项只影响对应测试；不代表套件功能失败。\n'
printf '  完整 DoH / 证书 / 抓包覆盖建议在 OpenWrt / Linux CI 或受控路由器上运行。\n'
exit 0
