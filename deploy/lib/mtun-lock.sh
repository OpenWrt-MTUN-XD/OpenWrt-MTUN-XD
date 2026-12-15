# 共享锁实现：mkdir 原子锁 + pid 记录 + 陈旧锁接管。
# 运行时由 install.sh / mtun-xd 各自注入；两份脚本保持自包含，不依赖本文件存在。
# 调用方约定：先定义 SUITE_LOCK、LOCKED=0；mtun-xd 额外定义 LOCK_HONOR_NESTED=1。
lock_acquire() {
    # mtun-xd 的嵌套调用（控制台升级 → install.sh → mtun-xd tool）由最外层持锁；
    # 子进程不再抢、也不去删。install.sh 不设置 LOCK_HONOR_NESTED，保持自己的安装锁。
    [ "${LOCK_HONOR_NESTED:-0}" = 1 ] && [ "${MTUN_XD_LOCKED:-0}" = 1 ] && return 0
    if mkdir "$SUITE_LOCK" 2>/dev/null; then
        echo $$ > "$SUITE_LOCK/pid" 2>/dev/null || { rmdir "$SUITE_LOCK" 2>/dev/null; return 1; }
        LOCKED=1
        return 0
    fi
    local old
    old=$(cat "$SUITE_LOCK/pid" 2>/dev/null)
    if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then
        return 1
    fi
    rm -rf "$SUITE_LOCK"
    mkdir "$SUITE_LOCK" 2>/dev/null || return 1
    echo $$ > "$SUITE_LOCK/pid" 2>/dev/null || return 1
    # ⚠️ 抢占不是原子：两个进程可能同时判定失败、交错 rm/mkdir。写完 pid 回读一遍，
    #    对不上说明被对方抢走了 —— 认输，别两个都以为持有锁。
    [ "$(cat "$SUITE_LOCK/pid" 2>/dev/null)" = "$$" ] || return 1
    LOCKED=1
    return 0
}

lock_release() {
    # ⚠️ 只删自己那把锁（接手过别人的陈旧锁时，pid 文件里是当前进程自己），
    #    否则退出时会把后来者的锁一起删了。
    [ "$LOCKED" = 1 ] && [ "$(cat "$SUITE_LOCK/pid" 2>/dev/null)" = "$$" ] \
        && rm -rf "$SUITE_LOCK"
    LOCKED=0
}
