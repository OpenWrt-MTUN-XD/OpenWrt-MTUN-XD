#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""打包自检 —— build.py 造出来的 ipk 里到底装了什么。

用法（仓库根）：

    python3 tests/test_package.py            # 造一遍 + 检
    python3 tests/test_package.py --no-build # 用现有的包检（CI 里已经造过时）
    python3 tests/test_package.py --strict   # 严格模式：任何 SKIP 直接失败（可配合 --no-build）

查的都是只有上机才暴露、本地 CI 一直绿的那类事：control 字段 / 版本号跟生成器一致、
三页 js 文件名带「版本 + 内容指纹」且 menu.d 指的路径真实存在、common_<版本>_<指纹>.js 在、
shell 脚本带执行位、目录条目齐全（opkg 不建父目录）、postinst / prerm 是 0755、
同样源码连造两次字节一致、install.sh 不写死包版本号。

退出码：0 全过；1 有失败项（逐条打出来）或严格模式下出现 SKIP。
"""
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NAME = 'luci-app-mtun-xd'
ARCH = 'all'

fails = []
notes = []
STRICT_MODE = False


def check(cond, msg, detail=''):
    if cond:
        notes.append('  ✔ ' + msg)
    else:
        fails.append(msg + (('（%s）' % detail) if detail else ''))


def skip(msg):
    """环境不具备时的明确跳过：打印但绝不计入通过数；严格模式直接失败。"""
    if STRICT_MODE:
        print('✘ 严格模式禁止 SKIP: ' + msg)
        raise SystemExit(1)
    print('  - SKIP: ' + msg)


def generator_version():
    p = os.path.join(ROOT, 'generator', 'app', 'state.js')
    m = re.search(r"APP_VERSION\s*=\s*['\"]v?([^'\"]+)['\"]", open(p, encoding='utf-8').read())
    if not m:
        raise SystemExit('✘ 读不到 generator/app/state.js 里的 APP_VERSION')
    return m.group(1).strip()


def build():
    r = subprocess.run([sys.executable, 'build.py', 'ipk'], cwd=ROOT,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode != 0:
        sys.stdout.write(r.stdout.decode('utf-8', 'replace'))
        raise SystemExit('✘ build.py ipk 失败')


def tar_members(tf):
    return {m.name.lstrip('./'): m for m in tf.getmembers() if m.name not in ('.', './')}


def main():
    global STRICT_MODE
    no_build = '--no-build' in sys.argv
    STRICT_MODE = ('--strict' in sys.argv
                   or os.environ.get('PACKAGE_CHECK_STRICT', '') == '1')
    ver = generator_version()
    ipk = os.path.join(ROOT, '%s_%s_%s.ipk' % (NAME, ver, ARCH))

    created_pkg = not os.path.exists(ipk)
    if not no_build or not os.path.exists(ipk):
        build()
    if not os.path.exists(ipk):
        raise SystemExit('✘ 没找到 %s' % os.path.basename(ipk))

    size = os.path.getsize(ipk)
    check(0 < size < 2 * 1024 * 1024, '包体积合理', '%d 字节' % size)

    with tarfile.open(ipk, 'r:gz') as outer:
        om = tar_members(outer)
        check('debian-binary' in om, '外层有 debian-binary')
        check('control.tar.gz' in om and 'data.tar.gz' in om, '外层有 control/data.tar.gz')
        ctl_bytes = outer.extractfile(om['control.tar.gz']).read()
        dat_bytes = outer.extractfile(om['data.tar.gz']).read()

    # ── control ────────────────────────────────────────────────────────────
    with tarfile.open(fileobj=io.BytesIO(ctl_bytes), mode='r:gz') as ctl:
        cm = tar_members(ctl)
        control = ctl.extractfile(cm['control']).read().decode('utf-8')
        postinst = cm.get('postinst')
        prerm = cm.get('prerm')
        check(postinst is not None and prerm is not None, '维护脚本齐全')
        check(postinst is not None and postinst.mode & 0o111 != 0,
              'control.tar.gz 里 postinst 可执行', oct(postinst.mode) if postinst else '缺失')
        check(prerm is not None and prerm.mode & 0o111 != 0,
              'control.tar.gz 里 prerm 可执行', oct(prerm.mode) if prerm else '缺失')

    fields = dict(re.findall(r'^([A-Za-z-]+):\s*(.*)$', control, re.M))
    check(fields.get('Package') == NAME, 'Package 名对', fields.get('Package'))
    check(fields.get('Version') == ver, 'Version 跟生成器一致', '%s vs %s' % (fields.get('Version'), ver))
    check(fields.get('Architecture') == ARCH, 'Architecture: all', fields.get('Architecture'))
    check(set(x.strip() for x in (fields.get('Depends') or '').split(',') if x.strip())
          == {'curl', 'luci-base', 'ca-bundle', 'kmod-tun'},
          'Depends 含 curl / luci-base / ca-bundle / kmod-tun', fields.get('Depends'))
    check('\r' not in control, 'control 里没有 CRLF（路由器不认）')

    # acl.d 写坏了要到路由器上才发现 —— 这里先解析一遍
    import json as _json
    acl_path = os.path.join(ROOT, 'package', 'usr', 'share', 'rpcd', 'acl.d', '%s.json' % NAME)
    try:
        _acl = _json.load(open(acl_path, encoding='utf-8'))
        check(NAME in _acl, 'acl.d 是合法 JSON 且含本包条目')
    except Exception as e:
        check(False, 'acl.d 能解析', str(e))

    # ── data ──────────────────────────────────────────────────────────────
    with tarfile.open(fileobj=io.BytesIO(dat_bytes), mode='r:gz') as dat:
        dm = tar_members(dat)
        names = set(dm)

        for rel in ('usr/sbin/mtun-xd', 'etc/init.d/mihomo',
                    'etc/init.d/mtun-xd-selfcheck',
                    'etc/hotplug.d/iface/90-mtun-xd-wan',
                    'usr/share/luci/menu.d/%s.json' % NAME,
                    'usr/share/rpcd/acl.d/%s.json' % NAME,
                    'usr/share/mtun-xd/mihomo-kwrt-nginx.sh',
                    'usr/share/mtun-xd/mihomo-haproxy.sh',
                    'www/luci-static/resources/mtun-xd/common.js'):
            check(rel in names, '包里在 %s' % rel)
        for rel in ('usr/sbin/mtun-xd', 'etc/init.d/mihomo',
                    'etc/init.d/mtun-xd-selfcheck',
                    'etc/hotplug.d/iface/90-mtun-xd-wan',
                    'usr/share/mtun-xd/mihomo-kwrt-nginx.sh',
                    'usr/share/mtun-xd/mihomo-haproxy.sh'):
            if rel in names:
                check(dm[rel].mode & 0o111 != 0, '%s 有执行位' % rel, oct(dm[rel].mode))
        dev_only = [n for n in names
                    if n.startswith(('tools/', 'tests/', 'deploy/'))
                    or n.endswith('mtun-lock.sh') or n.endswith('sync-lock.py')]
        check(not dev_only,
              '开发/测试文件与共享锁源码不进入安装包',
              ','.join(dev_only[:5]))

        # 三页 js：文件名必须带 版本+指纹（老的那份不带指纹的留着给老会话兜底）
        views = sorted(n for n in names if n.startswith('www/luci-static/resources/view/mtun-xd/')
                       and n.endswith('.js') and n.count('/') == 5)
        fingerprinted = [n for n in views
                         if re.search(r'(generator|panel|upgrade)_\d+_[0-9a-f]{6}\.js$', n)]
        check(len(fingerprinted) == 3, '三页 js 都带「版本+指纹」文件名',
              ','.join(os.path.basename(n) for n in fingerprinted))

        commons = [n for n in names if re.match(r'www/luci-static/resources/mtun-xd/common_\d+_[0-9a-f]{6}\.js$', n)]
        check(len(commons) == 1, 'common_<版本>_<指纹>.js 恰好一份', ','.join(commons))

        # menu.d 指的三个页面，包里必须真有
        menu_rel = 'usr/share/luci/menu.d/%s.json' % NAME
        if menu_rel in names:
            menu_src = dat.extractfile(dm[menu_rel]).read().decode('utf-8')
            try:
                json.loads(menu_src)
                check(True, 'menu.d 是合法 JSON')
            except Exception as e:
                check(False, 'menu.d 不是合法 JSON', str(e))
            paths = re.findall(r'"path"\s*:\s*"([^"]+)"', menu_src)
            check(len(paths) == 3, 'menu.d 里有 3 个页面路径', str(paths))
            for p in paths:
                want = 'www/luci-static/resources/view/%s.js' % p
                check(p.startswith('mtun-xd/') and re.search(r'_\d+_[0-9a-f]{6}$', p) is not None,
                      'menu.d 路径带指纹：%s' % p)
                check(want in names, 'menu.d 指的页面在包里：%s' % want)

        # 目录条目：opkg 不会自己建父目录
        dirs = {n.rstrip('/') for n, m in dm.items() if m.isdir()}
        need_dirs = set()
        for n in names:
            parts = n.split('/')
            for i in range(1, len(parts)):
                need_dirs.add('/'.join(parts[:i]))
        missing_dirs = sorted(d for d in need_dirs if d not in dirs)
        check(not missing_dirs, '父目录条目齐全', ','.join(missing_dirs[:3]))

        # 开发文件不许进包
        junk = [n for n in names if n.endswith(('.md', '.py', '.mjs', '.test.js'))
                or '/tests/' in n or n.startswith('tests/')]
        check(not junk, '包里没有开发文件', ','.join(junk[:3]))

        wan_rel = 'etc/hotplug.d/iface/90-mtun-xd-wan'
        wan_src = ''
        if wan_rel in dm:
            wan_src = dat.extractfile(dm[wan_rel]).read().decode('utf-8')
        check('ifup' in wan_src and 'ifupdate' in wan_src
              and 'nft add element' in wan_src and 'core-state' in wan_src
              and 'mihomo restart' in wan_src,
              'WAN hotplug guard 在地址变化时补 mihomo 本地地址集合，失败才重启')

    # N-12/N-13/N-17/N-18：状态三分支、失败原因、禁用态类名
    ui_src = open(os.path.join(ROOT, 'package/www/luci-static/resources/view/mtun-xd/upgrade.js'),
                  encoding='utf-8').read()
    check("raw.indexOf('未运行') === -1" not in ui_src, '内核不再用「未运行」单条判据（N-12 根因已删）')
    check(ui_src.count('版本无法读取') >= 2 and 'unknown:' in ui_src,
          '「已安装但版本无法读取」有独立文案与橙色胶囊')
    check(ui_src.count('errText(') >= 3, '失败原因经过 errText() 带出（coreAct + 两个启动失败出口）')
    check('.mh-btn[disabled]' in ui_src and "class: 'mh-btn mh-card-btn'" in ui_src
          and "class: 'mh-btn mh-core-btn ' + cls" in ui_src,
          '禁用态类名统一为 .mh-btn（升级按钮与启停按钮一致）')

    # 视图文件自愈：menu.d 引用带戳文件名、view 里 require 带戳模块，缺了都会整页 404
    post = open(os.path.join(ROOT, 'control/postinst'), encoding='utf-8').read()
    check('视图文件自愈' in post and '模块自愈' in post, 'postinst 同时自愈 view 与 require 的模块')
    check('0-9a-fA-F' in post, '剥戳正则同时兼容大小写十六进制')
    check('if [ "$fixed" = 1 ]; then' in post, '无需修补时整段不返回非零')
    sh_bin = ('C:/Program Files/Git/usr/bin/sh.exe' if os.path.exists('C:/Program Files/Git/usr/bin/sh.exe')
              else shutil.which('sh'))
    if sh_bin:
        import tempfile
        start_i = post.find('# ── 0.5) 视图文件自愈')
        end_i = post.find('# ── 开机自检')
        snippet = post[start_i:end_i] if start_i != -1 and end_i > start_i else ''
        check(bool(snippet), '能取出 postinst 的自愈片段')

        def run_selfheal(menu_paths, views, mods, pre_views=None):
            td = tempfile.mkdtemp(prefix='mtun-selfheal-')
            vdir = os.path.join(td, 'view'); os.makedirs(vdir)
            cdir = os.path.join(td, 'common'); os.makedirs(cdir)
            for name, body in views.items():
                open(os.path.join(vdir, name), 'w', encoding='utf-8').write(body)
            for name, body in mods.items():
                open(os.path.join(cdir, name), 'w', encoding='utf-8').write(body)
            for name, body in (pre_views or {}).items():
                open(os.path.join(vdir, name), 'w', encoding='utf-8').write(body)
            menu = os.path.join(td, 'menu.json')
            with open(menu, 'w', encoding='utf-8') as f:
                json.dump([{'action': {'path': p}} for p in menu_paths], f)
            env = dict(os.environ, VSUITE_MENU=menu, VSUITE_VDIR=vdir, VSUITE_CDIR=cdir,
                       PATH=os.path.dirname(sh_bin) + os.pathsep + os.environ.get('PATH', ''))
            r = subprocess.run([sh_bin, '-c', snippet], env=env, capture_output=True,
                               encoding='utf-8', errors='replace')
            stamped = os.path.join(vdir, 'upgrade_20261110_ABCDEF.js')
            return {
                'rc': r.returncode, 'out': r.stdout or '',
                'view': os.path.exists(stamped),
                'module': os.path.exists(os.path.join(cdir, 'common_20261110_ABCDEF.js')),
                'modules': sorted(os.listdir(cdir)),
                'stamped': open(stamped, encoding='utf-8').read() if os.path.exists(stamped) else None,
            }

        a = run_selfheal(['mtun-xd/upgrade_20261110_ABCDEF'],
                         {'upgrade.js': ('var C = require mtun-xd.common_20261110_ABCDEF as C;\n'
                                         'var U = require mtun-xd.util_20261110_ABCDEF;\n')},
                         {'common.js': '// common\n', 'util.js': '// util\n'})
        check(a['view'], '带戳 view 被补出（含大写十六进制）')
        check(a['module'], '带戳 require 模块被补出（带 as 别名）')
        check('util_20261110_ABCDEF.js' in a['modules'], '无 as 别名的 require 也能补出')
        check('视图文件自愈' in a['out'] and '模块自愈' in a['out'], '两类自愈都有可见提示')
        check(a['rc'] == 0, '自愈成功时 postinst 片段返回 0')

        b = run_selfheal(['mtun-xd/upgrade_20261110_ABCDEF'], {}, {},
                         pre_views={'upgrade_20261110_ABCDEF.js': '// keep\n'})
        check('自愈' not in b['out'], '文件已在时不重复复制')
        check(b['stamped'] == '// keep\n', '已存在文件内容不被覆盖')

        c = run_selfheal(['mtun-xd/upgrade_20261110_ABCDEF'], {}, {})
        check('视图文件缺失' in c['out'], '没有不带戳源文件时给出告警')
        check(c['rc'] == 0, '告警不把 postinst 判成失败')

    # ── install.sh：不再写死版本号 ─────────────────────────────────────────
    sh = open(os.path.join(ROOT, 'install.sh'), encoding='utf-8').read()
    check('VER_PKG' not in sh, 'install.sh 里没有写死的 VER_PKG')
    check('FILE="$PKG-$latest.apk"' in sh and 'FILE="${PKG}_${latest}_all.ipk"' in sh,
          'install.sh 用线上 latest 拼包文件名')
    check("OK: .* in [0-9]" in sh, 'install.sh 过滤 apk 的 OK 汇总行')
    check('ui_step "安装 mtun-xd"' in sh and 'ui_step "1/6 安装套件"' in sh,
          '安装输出使用步骤式标题')
    check('--no-scripts' in sh and 'MTUN_XD_STEPS=1 MTUN_XD_EMBEDDED=1' in sh,
          '安装器统一接管 postinst 后的结构化部署')
    check('不管核心 / 面板是不是已经齐全，都完整跑一遍六步' in sh,
          '已有组件时也始终显示完整安装步骤')
    check('抢占不是原子' in sh and 'cat "$SUITE_LOCK/pid"' in sh,
          'install.sh 锁接管会回读 pid，避免双持有')
    check("trap 'cleanup_install; exit 129' HUP" in sh,
          'install.sh 收到 HUP 时清理临时目录与锁')
    check(sh.index('lock_acquire || {') < sh.index('\nensure_curl\n')
          < sh.index('\nensure_haproxy\n'),
          'install.sh 的 curl / HAProxy 安装均在安装锁之后')
    check('timeout_usable()' in sh and 'pm_update()' in sh
          and 'MTUN_XD_UPDATE_TIMEOUT:-30' in sh,
          'install.sh 的 update 统一限时（默认 30 秒，可覆盖）')
    check(sh.count('pm_update apk || true') == 3 and sh.count('pm_update opkg || true') == 3
          and 'apk update >/dev/null' not in sh and 'opkg update >/dev/null' not in sh,
          'ensure_curl / ensure_haproxy / 安装包步骤的 apk/opkg update 全部走限时 helper')
    check('跳过更新，继续使用现有缓存索引' in sh
          and '被其他进程占用数据库锁' in sh and '超时（${lim} 秒）' in sh
          and 'sleep "$lim"' in sh,
          'update 超时/锁占用/失败均明确告警并跳过，无 timeout applet 时走后台看门狗')
    check('包内含不安全路径' in sh and 'data.tar.gz 内含不安全路径' in sh,
          'install.sh 在解包前拒绝绝对路径和 .. 成员')

    # 主脚本要真的会调随包的 nginx 适配（80 归 nginx 的固件）
    cli = open(os.path.join(ROOT, 'package', 'usr', 'sbin', 'mtun-xd'), encoding='utf-8').read()
    check('[ "$restore" = 1 ]' not in cli,
          'upgrade_ui 不再引用未定义 restore')
    subcgi = open(os.path.join(ROOT, 'generator', 'deploy', 'mihomo-sub'), encoding='utf-8').read()
    check("trap 'cleanup; exit 129' HUP" in cli
          and "trap 'cleanup_sub_files; exit 129' HUP" in subcgi,
          '套件 CLI 与订阅 CGI 收到 HUP 时都会清理临时文件/锁')
    check('[Hh][Tt][Tt][Pp]://*' in subcgi
          and '[ "$U_PORT" -ge 1 ]' in subcgi
          and '[Hh][Tt][Tt][Pp][Ss]://*) printf' in subcgi,
          '订阅 URL/重定向解析兼容大写协议并拒绝非法端口')
    lock_check = subprocess.run(
        [sys.executable, os.path.join(ROOT, 'tools', 'sync-lock.py'), '--check'],
        cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    check(lock_check.returncode == 0,
          '安装器与 CLI 的锁实现与 deploy/lib/mtun-lock.sh 同步')
    env_tool = os.path.join(ROOT, 'tools', 'check-test-env.sh')
    check(os.path.isfile(env_tool) and '缺 jq' in open(env_tool, encoding='utf-8').read(),
          '测试环境自检脚本存在且能单独报告 jq 缺失')
    views_dir = os.path.join(ROOT, 'package', 'www', 'luci-static', 'resources', 'view', 'mtun-xd')
    view_src = ''.join(open(os.path.join(views_dir, f), encoding='utf-8').read()
                       for f in ('panel.js', 'generator.js', 'upgrade.js'))
    check("style: '" not in view_src,
          'LuCI 三页的静态内联样式已收敛到共享 CSS 类')
    index_src = open(os.path.join(ROOT, 'generator', 'index.html'), encoding='utf-8').read()
    check('style="' not in index_src and '恢复备份配置' in index_src
          and 'class="btn btn-primary" id="apply-btn"' in index_src
          and 'class="btn btn-primary" id="download-btn"' not in index_src,
          '生成器 index.html 无内联样式，恢复按钮文案统一，载入为唯一主按钮')
    check('resolve_verified()' in subcgi and '_rh6=$(resolve_host_all' in subcgi
          and '_pin="[$_pin]"' in subcgi,
          '订阅解析 A 优先、AAAA 回退，并为 IPv6 固定连接目标')
    check('pagehide' in open(os.path.join(ROOT, 'package', 'www', 'luci-static',
          'resources', 'mtun-xd', 'common.js'), encoding='utf-8').read()
          and 'pagehide' in open(os.path.join(ROOT, 'package', 'www', 'luci-static',
          'resources', 'view', 'mtun-xd', 'upgrade.js'), encoding='utf-8').read(),
          'LuCI 主题监听与升级轮询在页面卸载时清理')
    check('NGINX_HELPER=/usr/share/mtun-xd/mihomo-kwrt-nginx.sh' in cli,
          '主脚本指向包内的 nginx 适配脚本')
    check('"$NGINX_HELPER" install' in cli, 'expose_on 会调 nginx 适配')
    nginx_helper = open(os.path.join(ROOT, 'deploy', 'mihomo-kwrt-nginx.sh'), encoding='utf-8').read()
    _pt_start = nginx_helper.find('prepare_tun() {')
    _pt_end = nginx_helper.find('\n}\n', _pt_start)
    _pt = nginx_helper[_pt_start:_pt_end + 3] if _pt_start != -1 and _pt_end != -1 else ''
    _i_cfg = _pt.find('tun_cfg_enabled')
    check('tun_cfg_enabled()' in nginx_helper and 'if ! tun_cfg_enabled; then' in _pt
          and 0 <= _i_cfg < _pt.find('tun_runtime') and 0 <= _i_cfg < _pt.find('ensure_kmod_tun'),
          'nginx prepare_tun 先判断当前配置启用 TUN，未启用直接跳过')
    release_md = open(os.path.join(ROOT, 'docs-site', 'reference', 'release.md'), encoding='utf-8').read()
    check('Firmware Release Asset' in release_md
          and 'luci-app-mtun-xd-<版本>-r1.apk' in release_md
          and 'luci-app-mtun-xd_<版本>-r1_all.ipk' in release_md
          and '不替换上面的基础包' in release_md,
          'release.md 资产清单包含固件工作流 -r1 资产，且注明不替换基础包')
    check('haproxy_ready()' in cli and 'HAPROXY_STATE' in cli,
          'expose_on 能识别 HAProxy 80 端口分流')
    check('从 HAProxy 迁回 uhttpd' in cli and 'Proxy raw stream' in cli,
          '固件恢复原生 80 代理后自动迁回 uhttpd')
    check('HAPROXY_HELPER=/usr/share/mtun-xd/mihomo-haproxy.sh' in cli
          and '_hout=$(sh "$HAPROXY_HELPER" install "$a" 2>&1)' in cli
          and 'ui_ok "on"' in cli,
          '不支持原始流代理时自动调用 HAProxy 助手，步骤 6 固定输出 ✔ on')
    # 核心选包：v3/v2 必须逐项校验（缺一项就降级），compatible 永远兜底 ——
    # 只凭 avx2 选 v3，会在“有 AVX2、缺 BMI2/FMA”的机器上直接 Illegal instruction。
    check('for t in avx2 bmi1 bmi2 fma f16c abm movbe' in cli,
          '核心选包：v3 按 avx2/bmi1/bmi2/fma/f16c/abm/movbe 逐项校验')
    check('for t in sse4_2 popcnt cx16 ssse3 sse4_1' in cli,
          '核心选包：v2 按 sse4_2/popcnt/cx16/ssse3/sse4_1 逐项校验')
    check(cli.count('v3ok=1') == 1 and cli.count('v2ok=1') == 1,
          '核心选包：v3/v2 只有一处置位（并列置 1 等于与关系变或关系）',
          'v3ok=1 x%d / v2ok=1 x%d' % (cli.count('v3ok=1'), cli.count('v2ok=1')))
    check("' lzcnt '" not in cli,
          '核心选包：不用 lzcnt 当 token（内核报的是 abm）')
    check(cli.count('mihomo-linux-amd64-compatible-${ver}.gz') == 3,
          '核心选包：v3/v2/v1 三条候选链都以 compatible 兜底',
          '出现 %d 次' % cli.count('mihomo-linux-amd64-compatible-${ver}.gz'))
    # 注意：HAProxy 两侧后端都得跟着现场走，写死会把面板或 LuCI 打到 502/503 ——
    # 内核侧地址由 expose_pick 探出来，LuCI 侧跟随 uhttpd 原来的监听地址（绑内网 IP 的固件回环上没有 8080）。
    helper_src = open(os.path.join(ROOT, 'deploy', 'mihomo-haproxy.sh'), encoding='utf-8').read()
    check('"$HAPROXY_HELPER" install "$a"' in cli,
          'HAProxy 后端用内核实际应答的地址（不写死 9090）')
    check('install_all "${2:-}"' in helper_src and 'server mihomo $tgt check' in helper_src,
          'HAProxy 助手按参数写后端地址')
    check('luci_addr()' in helper_src and 'server uhttpd $luci check' in helper_src,
          'HAProxy 的 LuCI 后端跟随 uhttpd 原监听（不写死 127.0.0.1:8080）')
    # 随包的两个 80 端口适配脚本也得过语法检查（CI 容易漏掉 deploy/ 这一层）
    for wf in ('ci.yml', 'release.yml'):
        wsrc = open(os.path.join(ROOT, '.github', 'workflows', wf), encoding='utf-8').read()
        check('sh tools/check-shell.sh' in wsrc,
              '%s 走统一的 shell 检查（覆盖 deploy/ 等全部脚本）' % wf)
    # 维护中心：start() 是 view 的方法、不在 render 闭包里 —— 里面只能碰 self._btnCore；
    # 直接写 btnCore 会抛 ReferenceError（点更新没反应、按钮还灰着）。
    upg = open(os.path.join(ROOT, 'package/www/luci-static/resources/view/mtun-xd/upgrade.js'),
               encoding='utf-8').read()
    sm = upg.find('start: function')
    se = upg.find('poll: function')
    body = upg[sm:se] if sm != -1 and se > sm else ''
    check(bool(body), 'upgrade.js 能定位 start() 函数体')
    # 只看「没有 self._ 前缀」的裸引用；self._btnCore.disabled 里也含 btnCore.，不能用 in
    bare = re.search(r'(?<![\w.])btnCore\.', body)
    check(bare is None,
          'start() 里不直接引用 render 闭包里的 btnCore（必须 self._btnCore）')
    check('self._btnCore' in body,
          'start() 通过 self._btnCore 锁启停按钮')

    # poll() 同样是 view 方法：里面只能调 self._coreRefresh，裸的 coreRefresh 会抛
    # ReferenceError，被 poll 的 catch 当成「DONE 还没好」→ 状态行永远停在「升级中…」。
    pm = upg.find('poll: function')
    pe = upg.find('handleSaveApply', pm) if pm != -1 else -1
    poll_body = upg[pm:pe] if pm != -1 and pe > pm else ''
    check(bool(poll_body), 'upgrade.js 能定位 poll() 函数体')
    bare_ref = re.search(r'(?<![\w._])coreRefresh\(', poll_body)
    check(bare_ref is None, 'poll() 里不直接引用 render 闭包里的 coreRefresh（必须 self._coreRefresh）')
    check('self._coreRefresh' in poll_body, 'poll() 通过 self._coreRefresh 恢复启停按钮')

    # UI 规范（AGENTS.md「UI 视觉与交互规范」）：五种状态色在明暗两套主题里都必须定义；
    # 日志只给状态值上色 —— 时间戳前缀与「状态：」必须保持正文色。
    css = open(os.path.join(ROOT, 'package/www/luci-static/resources/mtun-xd/common.js'),
               encoding='utf-8').read()
    for var in ('--mh-ok', '--mh-idle', '--mh-busy', '--mh-warn', '--mh-err'):
        check(css.count(var + ':') >= 2, '状态色 %s 在明暗两套主题里都有定义' % var)
    upgrade = open(os.path.join(ROOT, 'package/www/luci-static/resources/view/mtun-xd/upgrade.js'),
                   encoding='utf-8').read()
    check("addText(prefix, P.muted)" in upgrade, '日志时间戳前缀用 muted（不参与语义色）')
    check("addText(st[1], '')" in upgrade and "addText(st[2], lineColor(st[2]))" in upgrade,
          '日志只给「状态：」后面的值着色')

    # UI 规范（AGENTS.md）静态闸门：作用域、按钮尺寸、日志字号/着色、状态语义、文案
    upg = open(os.path.join(ROOT, 'package/www/luci-static/resources/view/mtun-xd/upgrade.js'),
               encoding='utf-8').read()
    st_i, po_i = upg.find('start: function'), upg.find('poll: function')
    rs_i, rs_end = upg.find('refreshStatus: function'), upg.find('start: function')
    for name, a, b in (('start', st_i, po_i), ('poll', po_i, upg.find('handleSaveApply')),
                       ('refreshStatus', rs_i, rs_end)):
        body = upg[a:b] if a != -1 and b > a else ''
        check(bool(body), 'upgrade.js 能定位 %s() 函数体' % name)
        for fn in ('coreRefresh', 'coreSet', 'btnCore'):
            bare = re.search(r'(?<![\w._])' + fn + r'\s*[.(]', body)
            check(bare is None, '%s() 里不裸引用 render 闭包的 %s' % (name, fn))
    btn_block = upg[upg.find("'.mh-btn{"):upg.find("'.mh-core-btn")]
    check('border-radius:10px' in btn_block and 'font-size:13px' in btn_block
          and 'min-width:92px' in btn_block and 'height:36px' in btn_block,
          '更新按钮 .mh-btn 基础尺寸（36 高 / radius 10 / 13px / 92px）')
    cb = upg[upg.find('var coreBtn'):upg.find('var btnCore')]
    check("class: 'mh-btn mh-core-btn ' + cls" in cb,
          '启停按钮复用 .mh-btn 基类，通过修饰类切换颜色/宽度/高度/圆角')
    check(
        "var btnCore = coreBtn('启动', 'mh-btn-start')" in upg
        and "var corebar = E('div', { class: 'mh-core-actions' }, [btnCore]);" in upg
        and "coreWord.textContent = running ? '停止' : '启动';" in upg
        and "coreDot.className = 'mh-core-dot ' + (running ? 'is-running' : 'is-stopped');" in upg
        and "btnCore.dataset.state = running ? 'running' : 'stopped';" in upg
        and "coreDot = E('span', { class: 'mh-core-dot is-stopped', 'aria-hidden': 'true' });" in upg
        and "btnCore.className = 'mh-btn mh-core-btn ' + (running ? 'mh-btn-stop' : 'mh-btn-start');" in upg
        and "coreAct(coreState === 'running' ? 'core-stop' : 'core-start');" in upg
        and '.mh-core-btn{min-width:104px;gap:10px;height:30px;border-radius:999px;}' in upg
        and '.mh-core-btn{min-width:104px;gap:10px;height:36px;}' not in upg
        and '.mh-core-dot{width:15px;height:15px;border-radius:50%' in upg
        and '.mh-core-btn[data-state="running"]{background:linear-gradient(180deg,var(--mh-btn-run,#15803d) 0%,color-mix(in srgb,var(--mh-btn-run,#15803d) 86%,black) 100%);box-shadow:0 3px 8px color-mix(in srgb,var(--mh-btn-run,#15803d) 28%,transparent),inset 0 1px 0 rgba(255,255,255,.18);}' in upg
        and '.mh-core-btn[data-state="stopped"]{background:linear-gradient(180deg,color-mix(in srgb,var(--mh-idle) 75%,black) 0%,color-mix(in srgb,var(--mh-idle) 55%,black) 100%);box-shadow:0 3px 8px rgba(0,0,0,.16),inset 0 1px 0 rgba(255,255,255,.14);}' in upg
        and '.mh-core-btn[data-state="running"]:hover:not([disabled]){box-shadow:0 5px 13px color-mix(in srgb,var(--mh-btn-run,#15803d) 30%,transparent)!important;}' in upg
        and '.mh-core-btn[data-state="stopped"]:hover:not([disabled]){box-shadow:0 5px 13px rgba(0,0,0,.18)!important;}' in upg
        and '.mh-core-dot.is-running{background:var(--mh-btn-stop,#c03f3d);}' in upg
        and '.mh-core-dot.is-stopped{background:var(--mh-btn-start,#1b66bd);}' in upg
        and '--mh-btn-run:#15803d' in css
        and '▶  启动服务' not in upg and '■  停止服务' not in upg
        and 'btnStart' not in upg and 'btnStop' not in upg,
        '维护中心单按钮：30px 高胶囊 + 状态渐变/柔和阴影；底色表状态、圆点表动作，按运行态切换文案/颜色/命令')
    check('font-size:15px' not in upg, '日志正文不得顶到 15px（保持低于 16px 标题）')
    check('font-size:14px;line-height:1.65' in upg, '日志正文 14px / 行高 1.65')
    lc = upg[upg.find('var LINE_COLORS'):upg.find('];', upg.find('var LINE_COLORS'))]
    check('▶' in lc and '→' in lc, 'LINE_COLORS 覆盖 ▶ 与 →')
    check("m[1] === '内核'" in upg and "setP(map[m[1]], 'running', '运行中')" in upg
          and "setP(map[m[1]], 'running', '已安装')" not in upg,
          '面板/控制台已安装时状态胶囊统一显示「运行中」')
    ll = upg[upg.find('function logLine'):upg.find('return view.extend')]
    check('.replace(/\s+$/' in ll, 'logLine 追加前 trimEnd，杜绝连续空行')
    check("coreLog('状态：" not in upg, '状态快照不写进日志（胶囊的职责）')
    check("coreLog('OK" not in upg and "coreLog('FAIL" not in upg,
          '页面日志不用 ASCII OK/FAIL（统一 ✔/✘）')
    check("'版本无法读取' +" not in upg and "'版本无法读取：'" not in upg,
          '读版本失败用固定中文文案，不贴 rpcd 英文原文')

    # 风险提示只放「运行日志」标题右侧，不冒充日志条目；正则只认基础码点
    check('（升级核心会断网几秒，失败自动回滚）' in upg, '风险提示常驻在「运行日志」同一排、水平居中')
    check('withPrefix' not in upg and '_prefix' not in upg,
          '日志首行不再注入页面自造的提示（前缀机制已移除）')
    check("logLine(out, '⚠️" not in upg, '日志里不再有页面自造的 ⚠️ 行')
    check('/^⚠/' in upg and '/^⚠️/' not in upg,
          '⚠️ 规则只认基础码点（不依赖 U+FE0F 变体选择符）')

    # 写盘 CGI 路径在 apply.js / btn.js 里是**刻意复制**的两份（两套 bundle 各自独立）：
    # 断言两边的字面量集合一致，改一处漏另一处会立刻红，比注释里的「两边一起改」可靠。
    cgi = {}
    for rel in ('generator/app/apply.js', 'generator/deploy/btn.js'):
        src = open(os.path.join(ROOT, rel), encoding='utf-8').read()
        cgi[rel] = set(re.findall(r"/cgi-bin/mihomo-apply", src))
    check(len(cgi['generator/app/apply.js']) > 0 and
          cgi['generator/app/apply.js'] == cgi['generator/deploy/btn.js'],
          '写盘 CGI 路径两边一致（apply.js / btn.js）')
    # 安装器挂的是 /www/cgi-bin/<名字>，名字必须跟 JS 调的那条路径的尾名一致
    gsh = open(os.path.join(ROOT, 'generator', 'deploy', 'generator.sh'), encoding='utf-8').read()
    mounted = set(re.findall(r'/www/cgi-bin/(mihomo-apply)', gsh))
    check(mounted == {'mihomo-apply'} and 'mihomo-apply' in
          set(p.rsplit('/', 1)[-1] for p in cgi['generator/app/apply.js']),
          '安装器挂载名与页面调用路径一致（mihomo-apply）')

    # 变量遮蔽：内层 `var X` 撞掉模块级同名变量时，node --check / 单测全绿，只有真的点一下才炸
    #（2026-11 实际事故：apply.js 的 `var doc` 让「载入配置文件」点了没反应）。零依赖、几秒钟。
    node = shutil.which('node')
    if node:
        r = subprocess.run([node, 'tools/check-shadow.mjs'], cwd=ROOT,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        out = r.stdout.decode('utf-8', 'replace').strip()
        check(r.returncode == 0, '生成器没有变量遮蔽', out.splitlines()[-1] if out else '')
    else:
        skip('变量遮蔽检查（没有 node）')

    check('expose_off' in cli and 'HAPROXY_UHTTPD_BAK' in cli,
          'expose off / uninstall 会恢复 uhttpd 80 监听')
    check('expose_ensure >/dev/null 2>&1 || true' in cli,
          '开机自检会重新收敛 80 端口路由')
    # 「已挂好 / on」必须真的能在 80 上打开面板，不能只看内核应答（假成功会让人以为面板能用）
    check('expose_live()' in cli and 'expose_probe "$cur" && expose_live' in cli,
          '80 端口状态以 /ui/ 实际可达为准')
    # 开机自检补装包：先落盘再执行（`curl | sh` 会把 curl 的失败吞成成功）
    check('selfcheck-install.sh' in cli and 'sh "$tmp" >/dev/null 2>&1' in cli,
          '开机自检补装时先下载再执行')

    # 装完先等 API 真应答，再挂 80 —— core_alive 只证明进程在，不证明 9090 能答
    _i_wait = cli.find('while ! expose_probe "$(expose_addr)"')
    _i_on = cli.find('if expose_on; then expose_ok=1; fi')
    check(_i_wait != -1 and _i_on != -1 and _i_wait < _i_on,
          'setup 先等单点 expose_probe 应答再挂 80')
    check('expose_pick >/dev/null 2>&1' not in cli,
          '等待循环不整轮跑全地址 expose_pick')
    check('已挂好（$cur，内核重启中）' in cli and '已挂载，但内核未运行' in cli,
          '已挂载但内核未运行时有独立文案')
    check('面板仅本机 $(expose_addr)' in cli,
          '提示里的面板地址来自 expose_addr')
    check(cli.count('elif [ "$expose_cfg" = "0" ]; then') >= 2
          and 'EXPOSE_ERR=\'\'\n    if [ "$cfg_bad" = 1 ]; then' in cli,
          'setup 先初始化 EXPOSE_ERR，并在 expose=0 时安全汇总（set -u 不误报未定义）')
    check('cur=$(expose_cur)\n        if [ -n "$cur" ] && expose_live; then\n            expose_ok=1\n            say "✔ 80 端口：已挂载（$cur）"' in cli
          and 'ui_warn "80 端口不可访问（配置里 expose=0；面板仅本机 $(expose_addr) 可访问）"' in cli
          and 'say "⚠️ 80 端口：配置里 expose=0，跳过挂载（面板仅本机 $(expose_addr) 可访问）"' not in cli
          and 'ui_warn "80 端口：配置里 expose=0，现有挂载保持不动"' not in cli,
          'expose=0 时按 80 实际可访问性统一输出：可访问报 on，不可访问才提示')
    check('expose_mounted()' in cli
          and '[ -f "$HAPROXY_STATE" ]' in cli
          and '[ -f "$NGINX_STATE" ]' in cli,
          'doctor 的挂载判据覆盖 uhttpd / HAProxy / nginx')
    check('已挂载，但 /ui/ 不可访问' in cli,
          '已挂载但 /ui/ 失败时按 core_alive 归因')
    check('[ "$cfg_bad" = 1 ]' in cli and '跳过挂载（避免 /ui/ 502）' in cli
          and 'if expose_probe "$(expose_addr)"; then' in cli,
          '配置校验失败或内核 API 未应答时不挂 80 端口')
    check('已回退本次 80 端口挂载' in cli,
          'uhttpd 挂载后 /ui/ 不通会回退，避免残留 502')
    check('cfg_test()' in cli and 'timeout 1 sh -c :' in cli
          and 'kill -0 "$_ctpid"' in cli and 'if command -v timeout' not in cli,
          '配置校验实测 timeout applet；不可用时用后台看门狗')
    _m_start = cli.find('expose_mounted() {')
    _m_end = cli.find('\n}\n', _m_start)
    _m = cli[_m_start:_m_end + 3] if _m_start != -1 and _m_end != -1 else ''
    check('[ -f "$HAPROXY_PID" ]' in _m and 'kill -0' in _m
          and '[ -f "$NGINX_LOC" ]' in _m,
          '挂载判据校验自有 HAProxy PID / nginx 挂载点')
    # 行为断言：API 全失败时函数应安静返回，不能把 unbound 漏到 stderr
    _fn_start = cli.find('panel_latest_ver() {')
    _fn_end = cli.find('\n}\n', _fn_start)
    if _fn_start != -1 and _fn_end != -1:
        _fn = cli[_fn_start:_fn_end + 3]
        _script = ("set -u\nGH_API='http://127.0.0.1:9'\nCF_API='http://127.0.0.1:9'\n"
                   "curl() { return 22; }\nrelease_asset_sha() { return 1; }\n"
                   + _fn + "\npanel_latest_ver\n")
        if shutil.which('sh'):
            _r = subprocess.run(['sh', '-u', '-c', _script],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            _err = _r.stderr.decode('utf-8', 'replace')
            check(_r.returncode != 0 and 'unbound' not in _err
                  and 'parameter not set' not in _err,
                  'panel_latest_ver 在 set -u 下 API 全失败不报 unbound', _err[:200])
        else:
            skip('panel_latest_ver 行为断言（没有 sh）')
    else:
        check(False, 'panel_latest_ver 行为断言（函数体没定位到）')
    check('80 端口：已挂载（${mounted:-$(expose_addr)}）' in cli,
          'SOFT 文案用实际挂载地址')
    check('仍可使用 9090' not in cli,
          '失败文案不再建议访问不可达的 9090')

    # 内核判活唯一入口：core_alive；按钮命令不得再裸 pidof
    check(cli.count('pidof mihomo') == 1, 'pidof mihomo 只出现在 core_alive 内')
    core_seg = cli[cli.find('core_alive()'):]
    core_seg = core_seg[:core_seg.find('\n}\n')]
    check('curl' not in core_seg and '9090' not in core_seg, 'core_alive 不依赖端口/API')
    check(' -t ' in core_seg, 'core_alive 排除 -t 校验进程')
    probe_seg = cli[cli.find('expose_probe()'):]
    check('core_alive || return 1' in probe_seg[:400], 'expose_probe 先短路 core_alive')
    for fn in ('core-state)', 'core-start)', 'core-stop)'):
        part = cli[cli.find(fn):]
        part = part[:part.find(';;')]
        check('core_alive' in part and 'pidof' not in part, fn[:-1] + ' 走 core_alive')

    # 生成器 CGI：先确认是我们自己的进程，再看 API；不再写死 9090
    cgi_path = os.path.join(ROOT, 'generator', 'deploy', 'mihomo-apply')
    if os.path.exists(cgi_path):
        cgi = open(cgi_path, encoding='utf-8').read()
        ch = cgi[cgi.find('core_healthy()'):]
        ch = ch[:ch.find('\n}\n')]
        check('core_alive || return 1' in ch, 'mihomo-apply 先判进程再探 API')
        check('127.0.0.1:9090' not in ch, 'mihomo-apply 不写死 9090')
        check('pidof' not in cgi, 'mihomo-apply 不自己判活（调 core-state）')
        check('/usr/sbin/mtun-xd core-state' in cgi, 'mihomo-apply 复用套件判活')
        check('docker' not in cgi, 'mihomo-apply 不保留 Docker 兜底')
        check("'/mihomo/'" not in cgi, 'mihomo-apply 不按进程名挑监听')

    # 卸载默认保留用户数据；只有显式 --purge 才全删；nginx 那套也要撤
    check('KEEP_CONFIG' in cli and 'uninstall [--purge|--keep-config]' in cli,
          'uninstall 支持安全保留与显式 purge')
    check('KEEP_CONFIG=1' in cli and '--purge|--all|purge)' in cli and 'ask_purge()' in cli,
          'uninstall 默认保留、交互确认后才 purge')
    check('[ -t 0 ]' in cli and '</dev/tty' not in cli, '非交互卸载不访问 /dev/tty')
    for step in ('1/4 停止服务', '2/4 删除核心', '3/4 卸载面板与配置工具', '4/4 清理数据'):
        check('ui_step "%s"' % step in cli, '卸载步骤：%s' % step)
    check('/tmp/mtun-xd.uninstall.log' in cli and 'mtun-xd 已完全卸载' in cli,
          '卸载隐藏包管理器流水账并收尾')
    for step in ('1/6 安装套件', '2/6 部署核心', '3/6 初始化默认配置', '4/6 部署 GEO 数据',
                 '5/6 部署面板与配置工具', '6/6 配置面板转发'):
        check('ui_step "%s"' % step in cli, '安装步骤：%s' % step)
    check('sh "$TMP/generator.sh" i >>"$STEP_LOG" 2>&1' in cli,
          '步骤模式收拢配置工具子安装器输出')
    check('"$NGINX_HELPER" uninstall' in cli, 'uninstall 会撤 nginx 那套')
    check('rm -rf "$BASE"' in cli, 'uninstall 会清 /etc/mihomo')
    check('rm -rf "$UI" "$CGI" "$SUBCGI"' in cli,
          'uninstall 会同时删掉订阅 CGI 软链')
    check('/tmp/mihomo-sub.*' in cli and '/tmp/mihomo-sub-err.*' in cli,
          'uninstall 会清订阅 CGI 临时文件')
    check('/tmp/mtun-xd.setup.log' in cli and '/tmp/mtun-xd.cfgtest' in cli,
          'uninstall 会清安装 / 校验临时日志')
    check('/tmp/mtun-xd.boot.log' in cli and '/tmp/mtun-xd.pm.log' in cli,
          'uninstall 会清开机自检与包管理器日志')
    check('/tmp/mtun-xd.lock' in cli, 'uninstall 会清安装锁（prerm 路径也清）')
    check('/tmp/mtun-xd-install.sh' in cli, 'uninstall 会清下载的安装脚本')
    check('/tmp/mtun-xd-install.*' in cli and '/tmp/mtun-xd.install.sh' in cli,
          'uninstall 会清安装脚本侧的临时物')
    check('/tmp/mtun-xd.[0-9]*' in cli, 'uninstall 会清按 PID 留下的运行期目录')
    check('Mihomo 核心运行正常（${corev:-未知}）' in cli
          and '配置文件校验通过' in cli and '端口转发正常（80）' in cli
          and '系统残留检查通过' in cli
          and 'MetaCubeXD 面板运行正常（%s）' in cli
          and '全部检查通过（%s/%s）' not in cli
          and '项通过，%s 错误，%s 警告' in cli
          and 'doctor "${2:-}"' in cli and '--verbose|-v' in cli
          and 'issues="${issues}[警告]' in cli,
          'doctor 默认 4 行摘要、--verbose 逐项清单，文案与末尾统计统一')
    check('悬空软链' in cli and 'for p in /tmp/mtun-xd-install.*' in cli,
          'doctor 残留检查覆盖悬空软链与安装临时物')
    check('GEO 数据时间戳异常' in cli and 'mtime=0' in cli
          and 'GEO 数据时间戳在未来' in cli,
          'doctor 对 mtime=0 / 未来时间戳不误报为几万天未更新')
    check('date -r "$1" +%s' in cli and 'file_mtime()' in cli,
          'file_mtime 在 stat 不可用时回退 date -r')
    check("printf '  ✔ MTUN-XD 安装完成\\n'" in cli
          and 'ui_ok "on"' in cli,
          '安装步骤输出缩进统一（on / 完成行均为 ✔ 行）')
    dbl = [i + 1 for i, ln in enumerate(cli.splitlines()) if ln.endswith(chr(92) * 2)]
    check(not dbl, '脚本无行尾双反斜杠（转义错位会静默断行）')
    check('NGINX_PREV' in cli and 'mv -f "$NGINX_PREV" "$NGINX_LOC"' in cli,
          'uninstall 会处理 nginx 遗留的 locations 与备份')
    check('rm -rf "$TMP"' in cli, 'uninstall 会清运行期暂存目录（prerm 路径）')
    check('/etc/hotplug.d/iface/90-mtun-xd-wan' in cli
          and '/tmp/mtun-xd-wan-guard.lock' in cli,
          'uninstall 包登记丢失时会清 WAN guard 与锁文件')
    # 核心 / 面板从官方 Release 下载前拿到 digest，第三方镜像也必须逐份校验
    check('release_asset_sha()' in cli and 'dl <github 路径> <落地文件> [期望 SHA-256]' in cli,
          '下载支持 SHA-256 校验')
    check("release_asset_sha MetaCubeX/mihomo \"$ver\" \"$f\"" in cli,
          '核心下载会查官方 SHA-256')
    check('release_asset_sha MetaCubeX/metacubexd "$ver" compressed-dist.tgz' in cli,
          '面板下载会查官方 SHA-256')
    # TUN（没有 /dev/net/tun 的固件）：装的时候补、卸的时候撤
    check('ensure_tun()' in cli and 'ensure_tun || say' in cli, 'setup 会补 TUN')
    check('rm -f "$TUN_INIT"' in cli, 'uninstall 会撤 TUN 补丁')
    # 装的时候环境要满足正常运行：预检 + 配置内核自检 + 起没起来
    check('preflight()' in cli and 'preflight || ok=0' in cli, 'setup 会做环境预检')
    check('"$BIN" -t -d' in cli, '起服务前用内核自检配置')
    check('core_running()' in open(os.path.join(ROOT, 'install.sh'), encoding='utf-8').read(),
          'install.sh 最后确认内核在跑')
    ins = open(os.path.join(ROOT, 'install.sh'), encoding='utf-8').read()
    check('mtun-xd.install.log' in ins and 'setsid_usable' in ins
          and 'detached=0' in ins and 'SSH 断开安装会中断' in ins
          and 'self_clean()' in ins and 'INSTALL_OK=1' in ins
          and '[ "${INSTALL_OK:-0}" = 1 ] && self_clean' in ins
          and 'trap self_clean EXIT' in ins,
          'install.sh 支持后台安装警告，成功后自删 /tmp 入口脚本')
    check(ins.count('luci-indexcache') >= 3, 'install.sh 装前 / 装后都清 LuCI 菜单缓存')
    check('install-log' in cli, 'CLI 有 install-log')
    # 开机自检：固件升级重启后自动补齐
    check('selfcheck()' in cli and 'pkg_registered()' in cli, 'CLI 有开机自检')
    check('mtun-xd-selfcheck enable' in open(os.path.join(ROOT, 'control', 'postinst'), encoding='utf-8').read(),
          'postinst 会启用开机自检')
    # 没变化就不重启内核（SSH 走代理出站，重启必断线）
    check('restart_needed()' in cli and 'START_STAMP' in cli, 'setup 未变化则不重启内核')

    # 「载入配置文件」要先用内核校验，失败恢复旧文件
    apply = open(os.path.join(ROOT, 'generator', 'deploy', 'mihomo-apply'), encoding='utf-8').read()
    check('"$TBIN" -t -d "$BASE" -f "$tmp"' in apply, '载入配置文件前会跑 mihomo -t')
    check('run_cfg_validate()' in apply and 'timeout 1 sh -c :' in apply
          and 'kill -0 "$_ctpid"' in apply and 'if command -v timeout' not in apply,
          '载入配置校验实测 timeout applet；不可用时用看门狗')
    check('core_healthy()' in apply and 'core_restart && core_healthy' in apply,
          '载入配置文件后确认内核已恢复（无法启动则回滚）')
    check('501 Not Implemented' in apply and 'command -v mihomo' in apply,
          '找不到校验器时拒绝写盘，而不是跳过校验')
    check('date +%s > /etc/mtun-xd.start.stamp' in apply,
          '载入配置文件成功后会更新启动时间戳（免得重装套件白重启内核）')
    check('CFG_BAK' in apply and 'mv -f "$CFG_BAK" "$CONFIG"' in apply,
          '载入配置文件失败会恢复旧配置')
    check('CFG_KEEP_BAK=1' in apply, '恢复失败时保留旧配置备份')
    check('count=10241' in apply and '10485760' in apply, '载入配置文件限制 10 MiB')
    applyjs = open(os.path.join(ROOT, 'generator', 'app', 'apply.js'), encoding='utf-8').read()
    check('fetchRevision' in applyjs and "'?rev=1'" in applyjs
          and "url += '?rev=' + encodeURIComponent(cfg.revision)" in applyjs
          and 'res.status === 409' in applyjs and 'res.status === 423' in applyjs
          and 'X-Mtun-Revision' not in applyjs and 'dump=1' in applyjs
          and 'restore-file' in applyjs and 'fetchCurrentConfig' in applyjs
          and 'restoreFromText' in applyjs and 'backup-btn' in applyjs,
          '配置工具读取 revision、备份/恢复复用写盘链路，409/423 有明确提示')
    check('current_revision()' in apply and 'GET:rev=1' in apply
          and 'lock_acquire' in apply and '409 Conflict' in apply
          and '423 Locked' in apply and 'rev=%s' in apply
          and 'X-Mtun-Revision' not in apply and 'GET:dump=1' in apply
          and 'Content-Disposition' in apply,
          'mihomo-apply 用 query 传 revision，带写锁、dump 备份与响应版本号')
    ui_js = open(os.path.join(ROOT, 'generator', 'app', 'ui.js'), encoding='utf-8').read()
    check('GET:net=1' in apply and 'wan_net_json' in apply and 'wan_mtu' in apply
          and 'wan_ipv6' in apply and '1280' in apply and '1500' in apply
          and 'fetchNetEnv' in applyjs and "'?net=1'" in applyjs
          and 'setNetEnv' in applyjs and 'setNetEnv' in ui_js
          and 'configAdviceParts(state, netEnv, activeNodes)' in ui_js
          and 'MH.yamlLoad(text)' in ui_js
          and 'renderConfigAdvice(adviceNodes)' in ui_js
          and 'function hideConfigAdvice()' in ui_js
          and 'if (!state.nodes.length) { hideConfigAdvice(); return; }' in ui_js
          and 'renderConfigAdvice([])' not in ui_js
          and 'renderConfigAdvice(null)' not in ui_js
          and re.search(r"renderPreviewEmpty\('导入节点后，将自动生成并显示 YAML 配置'\);.*?hideConfigAdvice\(\);\s*return false;", ui_js, re.S)
          and re.search(r"setStatus\('生成失败：' \+ e\.message, statusBaseKind\);\s*hideConfigAdvice\(\);", ui_js)
          and os.path.exists(os.path.join(ROOT, 'tests', 'test_apply_net.sh')),
          '配置工具经 GET ?net=1 读取 WAN 环境并刷新建议，按实际写入节点判定')
    check('unzip_usable()' in cli and 'unzip_usable || kit=' in cli
          and 'unzip_usable && have_unzip=1' in gsh,
          'zip/tar 选择先实测 unzip applet，坏链接不会误选 zip')
    check('MTUN_XD_PROC' in cli and 'pids# ' in cli
          and 'readlink "$_proc/$pid/exe"' in cli,
          'core_alive 缺 pgrep/pidof 时扫 /proc，缺 readlink -f 时回退普通 readlink')
    check('sha_file()' in cli and 'sha256sum "$1" 2>/dev/null' in cli
          and 'sha_of()' in apply and 'sha256_file()' in ins
          and 'tool_hash()' in gsh and 'sha256sum 2>/dev/null' in gsh,
          'sha256sum 坏 applet 时各脚本回退 openssl')
    check('setsid_usable()' in ins and 'setsid sh -c :' in ins,
          '后台安装前实测 setsid applet，坏链接退回 nohup')
    check('jsonfilter_ok()' in subcgi and 'jq_ok()' in subcgi
          and 'getent ahostsv4' in subcgi and '_r_out' in subcgi,
          'DoH 解析器实测可用；nslookup 无结果时回退 getent')
    check('doh_timeout()' in subcgi and 'timeout 1 sh -c :' in subcgi
          and 'if command -v timeout' not in subcgi,
          '订阅 DoH 超时同样实测 timeout applet')

    common = open(os.path.join(ROOT, 'package', 'www', 'luci-static', 'resources',
                               'mtun-xd', 'common.js'), encoding='utf-8').read()
    check("window.location.origin + '/version'" in common and 'res.status === 401' in common,
          '面板通过同源 /version 检查 80 反代')
    conn_labels = re.findall(r"label: '([^']+)', icon:", common)
    check('connTests: function' in common and 'this.connTests();' in common
          and "document.querySelector('#tabmenu ul.tabs')" in common
          and conn_labels == ['百度', '谷歌', 'GitHub']
          and 'var autoRun = function (li)' in common and 'autoRun(li);' in common
          and "fs.exec(SCRIPT, ['nettest'])" in common
          and "fs.exec(SCRIPT, ['nettest', it.key])" in common
          and '检测中…' in common and '点我检测' not in common,
          '顶部标签栏自动注入并由路由器检测百度 / 谷歌 / GitHub 三个连接', ','.join(conn_labels))
    _c0 = common.find('connTests: function')
    _c1 = common.find('\n\t// 面板地址 / 端口', _c0)
    _conn = common[_c0:_c1] if _c0 >= 0 and _c1 > _c0 else ''
    check(_conn != '' and "fs.exec(SCRIPT, ['nettest'])" in _conn
          and "fs.exec(SCRIPT, ['nettest', it.key])" in _conn
          and 'res.stdout' in _conn and 'JSON.parse' in _conn
          and 'fetch(' not in _conn and 'AbortController' not in _conn
          and 'tryNo' not in _conn and 'window.location.protocol' not in _conn
          and common.count('finish(btn, null)') >= 2
          and 'var(--mh-warn)' in common and 'var(--mh-ok)' in common
          and 'var(--mh-err)' in common
          and 'position:absolute' in common and 'left:50%' in common
          and 'translate(-50%,-50%)' in common and 'flex-wrap:wrap' in common
          and '.mh-conn-card{position:relative;display:flex;align-items:center;justify-content:center;gap:8px;min-width:165px;height:36px;padding:0 12px;' in common
          and 'border-radius:999px;background:var(--mh-card);color:var(--mh-text);' in common
          and '.mh-conn-txt{position:static;display:flex;flex-direction:row;align-items:baseline;gap:5px;min-width:0;line-height:1;white-space:nowrap;text-align:left;}' in common
          and '.mh-conn-card{flex:1 1 0;min-width:0;gap:4px;padding:0 8px 0 3px;height:36px;justify-content:flex-start;}' in common
          and '.mh-conn-txt{position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);flex-direction:column;align-items:center;gap:1px;line-height:1.2;text-align:center;}' in common
          and 'text-align:center;' in common
          and 'max-width:1320px' in common and 'max-width:600px' in common and 'max-width:380px' in common
          and 'data-argon-mode' in common and 'min-width:1321px' in common,
          '连接检测由主机侧 nettest 执行；延迟卡统一 36px 胶囊（等宽单行/390 手机图标靠左两行且无溢出），失败态与明暗主题齐全')
    _view_dir = os.path.join(ROOT, 'package', 'www', 'luci-static', 'resources', 'view', 'mtun-xd')
    _ui_views = {_v: open(os.path.join(_view_dir, _v + '.js'), encoding='utf-8').read()
                 for _v in ('panel', 'generator', 'upgrade')}
    check(all('.mh-conn-card' not in _s and '.mh-conn-txt' not in _s and 'mh-conn-preview-css' not in _s
              for _s in _ui_views.values())
          and common.count('.mh-conn-card{') == 3 and common.count('.mh-conn-txt{') == 2,
          '延迟卡胶囊样式只在 common.js 共享定义（桌面 + mobile + 窄屏），三个视图不重复覆盖')
    panel_js = open(os.path.join(ROOT, 'package', 'www', 'luci-static', 'resources',
                                'view', 'mtun-xd', 'panel.js'), encoding='utf-8').read()
    check('panelFrame: function (frame)' in common
          and 'mh-panel-frame-css' in common
          and '#__nuxt nav.fixed.bottom-0 > div{box-shadow:none!important;}' in common
          and 'C.panelFrame(frame);' in panel_js,
          '控制面板 iframe 底部固定导航去阴影，底部 15px 留白不被 shadow-lg 污染')
    check('html:not([data-argon-mode]) body[data-page^="admin-services-mtun-xd"]{overflow-y:auto;}' in common,
          '非 Argon 页面取消 Bootstrap 强制常驻滚动条，左右留白对称')
    check('html:not([data-argon-mode]) body[data-page^="admin-services-mtun-xd"] #maincontent.container{max-width:1180px;}' in common,
          'iStoreOS 24.10 Bootstrap 容器放宽到 1180px，MetaCubeXD 宽屏展开桌面布局')
    check("window.sessionStorage.setItem('mihomo-gen-from-panel', '1')" in view_src
          and 'if (viaHttp && panel.secret)' in view_src
          and "var loadPw = sameOriginEntry ? Promise.resolve('') : fs.exec(C.SCRIPT, ['toolpass'])" in view_src
          and "return loadPw.then(function (pw) {" in view_src
          and "src += '&panel_entry=1'" in view_src
          and "else if (pw) src += '#tool=' + encodeURIComponent(pw)" in view_src,
          '配置工具同源 iframe 走面板入口且不读取工具密码，避免 #tool 被代理带进请求行（HAProxy 400）；跨源保留回退')
    gate_src = open(os.path.join(ROOT, 'generator', 'app', 'gate.js'), encoding='utf-8').read()
    check('if (earlyFromPanel && earlyPanelEntry && earlySecret) {' in gate_src
          and 'verify(earlySecret).then(function (good) {' in gate_src
          and 'armReveal();   // 卡住了才亮卡片' not in gate_src
          and 'var REVEAL_MS' not in gate_src,
          '配置工具可信入口立即开门、慢网不闪密码框（后台静默验密，无自动 reveal）')
    _n0 = cli.find('nettest() {')
    _n1 = cli.find('\n# 日志裁剪', _n0)
    _net = cli[_n0:_n1] if _n0 >= 0 and _n1 > _n0 else ''
    _loop = _net.find('for key in $keys; do')
    check(_net != '' and 'nettest "${2:-}"' in cli
          and "url='http://www.baidu.com/'" in _net
          and "url='http://www.google.com/generate_204'" in _net
          and "url='http://github.com/'" in _net
          and _net.count('timeout 1 sh -c : >/dev/null 2>&1') == 1
          and 'have_timeout=1' in _net
          and 0 <= _net.find('timeout 1 sh -c : >/dev/null 2>&1') < _loop
          and 'timeout 2 curl -sS -I --connect-timeout 2 --max-time 2' in _net
          and 'curl -sS -I --connect-timeout 1 --max-time 1' in _net
          and 'if [ "$have_timeout" = 1 ]; then' in _net
          and "'%{time_total} %{http_code}\\n'" in _net
          and _net.count('-o /dev/null') == 4 and _net.count('"$url"') == 4
          and 'for n in 1 2' not in _net and '$dir/$key.$n' not in _net
          and '$2 ~ /^[1-9][0-9][0-9]$/' in _net and '$1+0 > 0' in _net
          and 'm*1000' in _net
          and '{"baidu":%s,"google":%s,"github":%s}' in _net,
          'CLI nettest：timeout 可用走 timeout 2 兜底，不可用回退 connect/max 1；同连接 2 次 HEAD 取最低')
    node_exe = shutil.which('node')
    node_ok = False
    node_err = 'node not found'
    if node_exe:
        _nr = subprocess.run(
            [node_exe, '-e',
             "const fs=require('fs'); new Function(fs.readFileSync(0,'utf8')); console.log('common.js syntax OK');"],
            input=common, capture_output=True, text=True, encoding='utf-8', errors='replace')
        node_ok = _nr.returncode == 0 and 'common.js syntax OK' in (_nr.stdout or '')
        node_err = (_nr.stderr or _nr.stdout or '')[-200:]
    check(node_ok, 'common.js 连接检测代码可被 Node 解析', node_err)
    _probe_js = r'''
const fs = require("fs");
const src = fs.readFileSync(0, "utf8");
const a = src.indexOf("var ICON_BAIDU");
const b = src.indexOf("\t\tvar mount = function", a);
if (a < 0 || b < 0) { console.log(JSON.stringify({error: "conn widget block not found"})); process.exit(0); }
const factory = new Function("fs", "SCRIPT",
  src.slice(a, b) + "\nreturn {run: run, autoRun: autoRun, ITEMS: ITEMS};");
class Btn {
  constructor() { this.attrs = {}; this.state = {textContent: "检测中…"}; }
  getAttribute(k) { return Object.prototype.hasOwnProperty.call(this.attrs, k) ? this.attrs[k] : null; }
  setAttribute(k, v) { this.attrs[k] = String(v); }
  removeAttribute(k) { delete this.attrs[k]; }
  querySelector() { return this.state; }
}
const tick = function() { return new Promise(function(resolve) { setImmediate(resolve); }); };
(async function() {
  let calls = [];
  const ok = {code: 0, stdout: '{"baidu":12.34,"google":23.45,"github":34.56}\n'};
  const fsMock = { exec: function(cmd, args) { calls.push([cmd].concat(args)); return Promise.resolve(ok); } };
  const api = factory(fsMock, "/usr/sbin/mtun-xd");
  const btns = [new Btn(), new Btn(), new Btn()];
  const li = { querySelectorAll: function() { return btns; } };
  api.autoRun(li);
  const busy = btns.map(function(b) { return b.getAttribute("data-busy") || ""; });
  await tick(); await tick();
  const auto = {
    calls: calls.slice(), busy: busy,
    states: btns.map(function(b) { return b.getAttribute("data-state"); }),
    texts: btns.map(function(b) { return b.state.textContent; })
  };
  calls = [];
  const one = new Btn();
  api.run(api.ITEMS[0], one);
  await tick(); await tick();
  const single = {calls: calls.slice(), state: one.getAttribute("data-state"), text: one.state.textContent};
  calls = [];
  fsMock.exec = function(cmd, args) { calls.push([cmd].concat(args)); return Promise.reject(new Error("rpc failed")); };
  const fail = new Btn();
  api.run(api.ITEMS[1], fail);
  await tick(); await tick();
  const failed = {calls: calls.slice(), state: fail.getAttribute("data-state"), text: fail.state.textContent};
  fsMock.exec = function() { return Promise.resolve({code: 1, stdout: ""}); };
  const bad = new Btn();
  api.run(api.ITEMS[2], bad);
  await tick(); await tick();
  const codebad = {state: bad.getAttribute("data-state"), text: bad.state.textContent};
  console.log(JSON.stringify({auto: auto, single: single, failed: failed, codebad: codebad}));
})().catch(function(e) { console.log(JSON.stringify({error: String(e && e.stack || e)})); });
'''
    timeout_res = {}
    if node_exe:
        _tr = subprocess.run([node_exe, '-e', _probe_js], input=common, capture_output=True,
                             text=True, encoding='utf-8', errors='replace')
        try:
            timeout_res = json.loads((_tr.stdout or '').strip().splitlines()[-1])
        except Exception:
            timeout_res = {}
    _au, _sg = timeout_res.get('auto', {}), timeout_res.get('single', {})
    _fl, _cb = timeout_res.get('failed', {}), timeout_res.get('codebad', {})
    check(_au.get('calls') == [['/usr/sbin/mtun-xd', 'nettest']]
          and _au.get('busy') == ['1', '1', '1']
          and _au.get('states') == ['ok', 'ok', 'ok']
          and _au.get('texts') == ['12.34 ms', '23.45 ms', '34.56 ms']
          and _sg.get('calls') == [['/usr/sbin/mtun-xd', 'nettest', 'baidu']]
          and _sg.get('state') == 'ok' and _sg.get('text') == '12.34 ms'
          and _fl.get('calls') == [['/usr/sbin/mtun-xd', 'nettest', 'google']]
          and _fl.get('state') == 'err' and _fl.get('text') == '连接失败'
          and _cb.get('state') == 'err' and _cb.get('text') == '连接失败',
          '主机侧检测：自动一次取三项、点击单项复测、RPC 失败回显连接失败', str(timeout_res)[:160])
    gen_css = open(os.path.join(ROOT, 'generator', 'app', 'style.css'), encoding='utf-8').read()
    check('window.visualViewport.height' in common
          and 'window.__mhFillVVApply' in common
          and "window.visualViewport.addEventListener('resize', apply)" in common
          and "window.visualViewport.removeEventListener('resize', window.__mhFillVVApply)" in common
          and 'body.no-nodes .step-scroll > #list-card { flex: 1 0 auto; }' in gen_css,
          '宿主按 visualViewport 定高、生成器空列表不压缩，适配 iOS Safari 底部工具栏')

    # curl 失败时会把**完整 URL** 打到 stderr（`-S` 是 show-error）——
    # 所有 curl 调用都必须把 stderr 吃掉，不然域名就从这里漏给用户了。
    naked = []
    for rel in ('install.sh', 'package/usr/sbin/mtun-xd', 'generator/deploy/generator.sh'):
        lines = open(os.path.join(ROOT, rel), encoding='utf-8').read().split('\n')
        i = 0
        while i < len(lines):
            block = lines[i]
            start = i + 1
            while block.rstrip().endswith('\\') and i + 1 < len(lines):
                i += 1
                block += ' ' + lines[i]
            s = block.strip()
            if not s.startswith('#') and re.search(r'(^|[\s($])curl\s+-', block):
                if not re.search(r'2>\s*/dev/null|2>&1', block):
                    naked.append('%s:%d' % (rel, start))
            i += 1
    check(not naked, 'curl 的报错（含 URL）都被吞掉了', ','.join(naked[:3]))

    sys.path.insert(0, ROOT)
    import build as build_mod
    check('location.origin' in build_mod.INDEX_HTML, '下载页按当前域名现拼安装命令')
    check('/tmp/mtun-xd-install.sh' in build_mod.INDEX_HTML,
          '下载页使用先下载再执行，避免双 Shell 提示符')

    # dist 的保留策略：当前版 + 上一版，两种外壳都要留
    names = [
        '%s-1.2.4.apk' % NAME, '%s_1.2.4_all.ipk' % NAME,
        '%s-1.2.3.apk' % NAME, '%s_1.2.3_all.ipk' % NAME,
        '%s-1.2.2.apk' % NAME, '%s_1.2.2_all.ipk' % NAME,
        'install.sh', 'latest.txt',
    ]
    kept = build_mod.keep_pkgs(names, '1.2.4')
    want = {'%s-1.2.4.apk' % NAME, '%s_1.2.4_all.ipk' % NAME,
            '%s-1.2.3.apk' % NAME, '%s_1.2.3_all.ipk' % NAME}
    check(kept == want, 'dist 只留当前版 + 上一版', ','.join(sorted(kept)))
    check(build_mod.keep_pkgs(['%s-1.2.4.apk' % NAME], '1.2.4') == {'%s-1.2.4.apk' % NAME},
          '还没有上一版时只留当前')

    td_prev = tempfile.mkdtemp(prefix='mtun-dist-prev-')
    try:
        for n in ('%s-1.0.0.apk' % NAME, '%s_1.0.0_all.ipk' % NAME,
                  '%s-%s.apk' % (NAME, ver), '%s_%s_all.ipk' % (NAME, ver)):
            open(os.path.join(td_prev, n), 'wb').close()
        prev_cur = build_mod.previous_version(td_prev)
        check(prev_cur == '1.0.0',
              'previous_version(%s) 返回 1.0.0' % ver, prev_cur)
    finally:
        shutil.rmtree(td_prev, ignore_errors=True)

    # ── CHANGELOG 必须真的写了这一版 ───────────────────────────────────────
    # ⚠️ 必须调 build.py 的生产函数，别在这儿另写一份正则：两边规则一分家，
    #    测试就会在「发版说明要丢整节」的那一刻恰好变绿（比没有断言更糟）。
    if os.path.exists(os.path.join(ROOT, 'CHANGELOG.md')):
        sec = build_mod.changelog_section(ver)
        check(len(sec) > 40, 'build.py 能从 CHANGELOG 取到当前版本说明（%s）' % ver, '%d 字符' % len(sec))

    # ── 状态文案 ↔ 安装脚本判据必须一致 ──────────────────────────────────
    # install.sh 的 core_running() 是「跑 status | head -1 | grep 运行中」；
    # 文案变更会导致静默失配（2026-11-17 客户案例：内核正常，安装却报告「未运行」）。
    sbin_src = open(os.path.join(ROOT, 'package/usr/sbin/mtun-xd'), encoding='utf-8').read()
    inst_src = open(os.path.join(ROOT, 'install.sh'), encoding='utf-8').read()
    check('（运行中）' in sbin_src, 'status 输出含「（运行中）」')
    check('corestate' in inst_src, 'install.sh 用 corestate 判断内核状态')
    # 封死「改个引号就绕过」：只要 install.sh 里出现「运行中」就算失败
    check('运行中' not in inst_src, 'install.sh 不再依赖显示文案判断内核状态')
    check('corestate()' in sbin_src, '套件提供 corestate 命令')
    check('echo "MTUN-XD：' in sbin_src and 'echo "配置工具：' not in sbin_src,
          'status 统一显示 MTUN-XD 一个版本，不再单列配置工具版本')
    up_js_path = os.path.join(ROOT, 'package/www/luci-static/resources/view/mtun-xd/upgrade.js')
    up_js = open(up_js_path, encoding='utf-8').read() if os.path.exists(up_js_path) else ''
    check("'MTUN-XD': 'console'" in up_js, '维护中心读取 MTUN-XD 版本行')
    check("kind: 'console', title: '墨枢云境'" in up_js
          and "title: '管理套件'" not in up_js,
          '维护中心第三张卡标题为「墨枢云境」')

    # ── 1.0.0 前代码残留清理（历史 CHANGELOG 记录仍保留）────────────────────
    build_src = open(os.path.join(ROOT, 'build.py'), encoding='utf-8').read()
    changelog_src = open(os.path.join(ROOT, 'CHANGELOG.md'), encoding='utf-8').read()
    kit_src = open(os.path.join(ROOT, 'generator/deploy/generator.sh'), encoding='utf-8').read()
    template_src = open(os.path.join(ROOT, '.github/ISSUE_TEMPLATE/bug_report.yml'),
                        encoding='utf-8').read()
    check(not os.path.exists(os.path.join(ROOT, 'r2.json')),
          '旧 GitHub 审计快照 r2.json 已从仓库移除')
    changelog_heads = re.findall(r'^## (.+)$', changelog_src, re.M)
    changelog_secs = {}
    for m in re.finditer(r'^## ([^\n]+)\n(.*?)(?=^## |^# |\Z)', changelog_src, re.M | re.S):
        changelog_secs[m.group(1).strip()] = m.group(2).strip()
    old_heads = [h for h in changelog_heads if re.match(r'^20\d{2}\.\d{1,2}\.\d{1,2}$', h)]
    check('1.0.1' in changelog_heads and '1.0.0' in changelog_heads and
          changelog_heads.index('1.0.1') < changelog_heads.index('1.0.0') and
          len(changelog_secs.get('1.0.1', '')) > 40 and
          len(changelog_secs.get('1.0.0', '')) > 40,
          'CHANGELOG 顶部保留当前 1.0.1、1.0.0 版本段落及原有顺序')
    check(len(old_heads) == 89 and old_heads[0] == '2027.01.28' and
          old_heads[-1] == '2026.11.01' and
          changelog_heads.index('1.0.0') + 1 == changelog_heads.index(old_heads[0]) and
          all(changelog_secs.get(h, '').strip() for h in old_heads),
          '1.0.0 前旧日期 CHANGELOG 历史段落完整保留且未被清空',
          'old=%d' % len(old_heads))
    check('8.9.11' not in build_src and 'VERSION = _generator_version()' in build_src and
          '无法从 generator/app/state.js 读取 APP_VERSION' in build_src,
          'build.py 移除 8.9.11 兜底，APP_VERSION 缺失时明确报错')
    check('panel_patched' not in sbin_src and '8.8.4' not in sbin_src,
          '移除 ≤8.8.4 面板测速链接修补与恢复分支')
    check("'控制台': 'console'" not in up_js and 'isLegacyDate' not in up_js and
          '|控制台' not in up_js,
          '维护中心移除旧「控制台」状态行与旧日期比较分支')
    check('SI="$BASE/install.sh"' not in kit_src and 'console) upgrade_console' not in kit_src and
          'function isdate' not in kit_src,
          'generator.sh 移除旧套件 install.sh 回退与旧日期比较分支')
    suite_block = template_src.split('id: suite-version', 1)[-1].split('- type:', 1)[0]
    check(bool(re.search(r'placeholder: \d+\.\d+\.\d+', suite_block)),
          'Issue 模板套件版本占位符改为 SemVer')

    # ── 终端输出排版：标题/结论前不允许自带空行（交互输出用真终端验证过，这里做静态兜底）──
    check("printf '\\n▶" not in sbin_src and "printf '\\n▶" not in inst_src,
          '步骤标题前不补空行')
    check("printf '\\n✔" not in sbin_src and "printf '\\n✔" not in inst_src,
          '结论行前不补空行')
    check("printf '\\n  是否" not in sbin_src, '卸载提问前不补空行')
    check("printf '\\n  ✘" not in sbin_src, '失败行前不补空行')

    # ── 固件编译适配层（openwrt/）：不能和独立安装跑出两套逻辑 ──────────────
    fw_mk = os.path.join(ROOT, 'openwrt/Makefile')
    fw_boot = os.path.join(ROOT, 'openwrt/files/mtun-xd-firstboot')
    fw_cfg = os.path.join(ROOT, 'openwrt/files/mtun-xd.config')
    check(os.path.exists(fw_mk), '固件包定义 openwrt/Makefile 存在')
    check(os.path.exists(fw_boot) and os.path.exists(fw_cfg), '固件首次开机脚本与配置齐全')
    if os.path.exists(fw_mk):
        mk = open(fw_mk, encoding='utf-8').read()
        app_ver = re.search(r"APP_VERSION\s*=\s*'v([^']+)'",
                            open(os.path.join(ROOT, 'generator/app/state.js'), encoding='utf-8').read())
        want = app_ver.group(1) if app_ver else ''
        got = re.search(r'PKG_VERSION:=\s*(\S+)', mk)
        check(bool(got) and got.group(1) == want,
              '固件包版本与 APP_VERSION 一致（%s）' % want)
        check('$(PKG_BUILD_DIR)/package/.' in mk, '固件包直接复用 package/ 目录')
        check('mtun-xd setup' not in mk, '固件包不重复实现 setup')
    if os.path.exists(fw_boot):
        boot = open(fw_boot, encoding='utf-8').read()
        check('mtun-xd setup' in boot, '首次开机调用同一个 setup 实现')
        check('mtun-xd-firstboot.done' in boot, '首次开机有完成标记，不重复执行')

    # ── SemVer 版本规范 ───────────────────────────────────────────────────
    check(bool(build_mod.SEMVER_RE.match(ver)), 'APP_VERSION 符合 SemVer（%s）' % ver)
    check(build_mod.validate_app_version(ver) == ver, 'APP_VERSION 通过发布版本校验')
    plus_bad = []
    for bad_v in ('1.0.0+exp.sha-123', '1.0.0-beta.1+exp.sha-123'):
        try:
            build_mod.validate_app_version(bad_v)
            plus_bad.append(bad_v)
        except SystemExit:
            pass
    check(not plus_bad, 'APP_VERSION 明确拒绝 +build metadata', ','.join(plus_bad))
    check(build_mod.validate_app_version('1.0.0-beta.1') == '1.0.0-beta.1',
          '预发布 APP_VERSION 仍允许（-alpha.N / -beta.N / -rc.N）')
    order = ['1.0.0-alpha.1', '1.0.0-alpha.2', '1.0.0-alpha.10', '1.0.0-beta.1',
             '1.0.0-rc.1', '1.0.0', '1.0.1', '1.1.0', '2.0.0']
    keys = [build_mod.ver_key(v) for v in order]
    check(all(k is not None for k in keys) and all(keys[i] < keys[i + 1] for i in range(len(keys) - 1)),
          'SemVer 预发布排序：alpha < beta < rc < 正式版')
    check(build_mod.ver_key('1.0.0-r1') == build_mod.ver_key('1.0.0'),
          '-rN 打包修订不参与版本优先级')
    check(build_mod.ver_key('2027.01.28') is None,
          '旧日期命名不再参与 SemVer 排序')
    check(build_mod.ver_key('1.0.0+exp.sha-123') == build_mod.ver_key('1.0.0'),
          '+build metadata 不参与版本优先级')
    check(build_mod.apk_pkg_version('1.0.0-alpha.2') == '1.0.0_alpha2' and
          build_mod.apk_pkg_version('1.0.0-beta.1') == '1.0.0_beta1' and
          build_mod.apk_pkg_version('1.0.0-rc.1') == '1.0.0_rc1' and
          build_mod.apk_pkg_version('1.0.0') == '1.0.0',
          'APK 包版本映射：SemVer 预发布 → Alpine 后缀')
    try:
        build_mod.apk_pkg_version('1.0.0-preview.1')
        apk_reject_ok = False
    except SystemExit:
        apk_reject_ok = True
    check(apk_reject_ok, 'APK 不支持的 SemVer 预发布标识在构建前被拒绝')
    check(build_mod.release_title() == 'MTUN-XD v%s' % ver,
          'GitHub Release 标题为 MTUN-XD vX.Y.Z', build_mod.release_title())
    check('**版本**：`v%s`' % ver in build_mod.release_body([]),
          'Release 正文使用 vX.Y.Z 版本号')
    rel_body = build_mod.release_body([])
    rel_rows = build_mod._release_package_rows([
        '%s-1.2.0.apk' % build_mod.NAME,
        '%s_1.2.0_all.ipk' % build_mod.NAME,
    ])
    orig_changelog_section = build_mod.changelog_section
    try:
        build_mod.changelog_section = lambda _ver: ''
        empty_rel_body = build_mod.release_body([])
    finally:
        build_mod.changelog_section = orig_changelog_section
    rel_wf = open(os.path.join(ROOT, '.github', 'workflows', 'release.yml'), encoding='utf-8').read()
    check(
        '## 更新内容' in rel_body
        and '## 版本与安装包' in rel_body
        and '**版本**：`v%s`' % ver in rel_body
        and '| 安装包 | 版本 | 适用场景 |' in rel_body
        and not re.search(r'[\U0001F000-\U0001FAFF]', rel_body)
        and not any(ch in rel_body for ch in ('📣', '💽', '📦', '🧊'))
        and len(rel_rows) == 2
        and all(r.startswith(('| APK ', '| IPK ')) for r in rel_rows)
        and not any('🧊' in r for r in rel_rows)
        and '## 更新内容' in empty_rel_body
        and '## 版本与安装包' in empty_rel_body
        and '- 常规维护更新' in empty_rel_body
        and '/^## 更新内容/' in rel_wf
        and '## 📣 更新内容' not in rel_wf,
        'Release 正文/安装包表无 emoji，小节固定且空 CHANGELOG 回退「- 常规维护更新」')

    # publish_release 幂等补齐：mock api，不访问真实 GitHub；已发布内容绝不 PATCH/DELETE/重传
    def _pub_files(parent):
        os.makedirs(parent, exist_ok=True)
        names = ('%s-%s.apk' % (build_mod.NAME, ver), '%s_%s_all.ipk' % (build_mod.NAME, ver))
        made = []
        for i, fn in enumerate(names):
            p = os.path.join(parent, fn)
            with open(p, 'wb') as f:
                f.write(('fixture-%d-%s\n' % (i, fn)).encode())
            made.append(p)
        return made

    class _FakeReleaseAPI:
        def __init__(self, exists=False, assets=None, upload_fail=()):
            self.exists = exists
            self.assets = list(assets or [])
            self.upload_fail = set(upload_fail)
            self.calls = []
            self.rid = 4242

        def uploads(self):
            return [c['url'].split('?name=', 1)[1] for c in self.calls
                    if c['method'] == 'POST' and '/assets?name=' in c['url']]

        def __call__(self, url, data=None, method=None, ctype='application/json'):
            if method is None:
                method = 'POST' if data is not None else 'GET'
            self.calls.append({'method': method, 'url': url, 'data': data, 'ctype': ctype})
            if method == 'POST' and url.endswith('/releases'):
                if self.exists:
                    return 422, {}
                self.exists = True
                return 201, {'id': self.rid}
            if method == 'GET' and '/releases/tags/' in url:
                if self.exists:
                    return 200, {'id': self.rid, 'body': 'stale published body', 'name': 'stale name'}
                return 404, {}
            if method == 'GET' and url.endswith('/releases/%d/assets' % self.rid):
                return 200, list(self.assets)
            if method == 'POST' and '/assets?name=' in url:
                fn = url.split('?name=', 1)[1]
                if fn in self.upload_fail:
                    return 500, {}
                if any(a['name'] == fn for a in self.assets):
                    return 422, {}
                self.assets.append({'name': fn, 'id': 700 + len(self.assets)})
                return 201, {'id': 700 + len(self.assets)}
            return 200, {}

    td_pub = tempfile.mkdtemp(prefix='mtun-publish-api-')
    try:
        made = _pub_files(os.path.join(td_pub, 'files'))
        want = {os.path.basename(p) for p in made}

        f = _FakeReleaseAPI()
        ok = build_mod.publish_release(made, api=f, token='test-token')
        check(ok and set(f.uploads()) == want
              and not any(c['method'] in ('PATCH', 'DELETE') for c in f.calls),
              'publish_release 新建 Release：全部附件上传成功才返回 True，不 PATCH/DELETE')

        existing = {'name': os.path.basename(made[0]), 'id': 11}
        f = _FakeReleaseAPI(exists=True, assets=[existing])
        ok = build_mod.publish_release(made, api=f, token='test-token')
        check(ok and f.uploads() == [os.path.basename(made[1])]
              and not any(c['method'] in ('PATCH', 'DELETE') for c in f.calls),
              'publish_release 已有 Release（422→200）：只补缺失附件，不 PATCH/DELETE、不重传同名附件')

        f = _FakeReleaseAPI(exists=True, assets=[{'name': n, 'id': 20} for n in sorted(want)])
        ok = build_mod.publish_release(made, api=f, token='test-token')
        check(ok and not f.uploads()
              and not any(c['method'] in ('PATCH', 'DELETE') for c in f.calls),
              'publish_release 已有 Release 且正文不同：不发 PATCH，已有同名附件不重传')

        f = _FakeReleaseAPI(exists=True, assets=[existing], upload_fail={os.path.basename(made[1])})
        ok = build_mod.publish_release(made, api=f, token='test-token')
        check(not ok and f.uploads() == [os.path.basename(made[1])]
              and not any(c['method'] in ('PATCH', 'DELETE') for c in f.calls),
              'publish_release 已有 Release 补传失败：返回 False，且不 PATCH/DELETE')

        f = _FakeReleaseAPI(upload_fail={os.path.basename(made[1])})
        ok = build_mod.publish_release(made, api=f, token='test-token')
        check(not ok and set(f.uploads()) == want
              and not any(c['method'] in ('PATCH', 'DELETE') for c in f.calls),
              'publish_release 新建 Release 任一附件上传失败：返回 False')
    finally:
        shutil.rmtree(td_pub, ignore_errors=True)

    # 版本归一：mtun-xd norm_ver 与 install.sh ver_base 必须同口径（含 APK 预发布回读）
    def _shell_fn(src, name):
        m = re.search(r'^%s\(\) \{.*?^\}' % re.escape(name), src, re.M | re.S)
        return m.group(0) if m else ''
    norm_fn = _shell_fn(sbin_src, 'norm_ver')
    base_fn = _shell_fn(inst_src, 'ver_base')
    check(bool(norm_fn) and bool(base_fn), '能取出 mtun-xd norm_ver 与 install.sh ver_base')
    if not sh_bin:
        check(False, '版本归一行为断言未执行：找不到 sh，不能计为通过')
    elif not norm_fn or not base_fn:
        check(False, '版本归一行为断言未执行：无法提取 norm_ver / ver_base，不能计为通过')
    else:
        vs = ['v1.0.0', '1.0.0-r1', '1.0.0-beta.1-r1',
              '1.0.0_beta1', '1.0.0_beta1-r2', '1.0.0_alpha2', '1.0.0_rc1']
        ws = ['1.0.0', '1.0.0', '1.0.0-beta.1',
              '1.0.0-beta.1', '1.0.0-beta.1', '1.0.0-alpha.2', '1.0.0-rc.1']
        outs = {}
        sh_env = dict(os.environ, PATH=os.path.dirname(sh_bin) + os.pathsep + os.environ.get('PATH', ''))
        for label, fn, fname in (('mtun-xd', norm_fn, 'norm_ver'), ('install.sh', base_fn, 'ver_base')):
            script = fn + '\nfor x in ' + ' '.join(vs) + '; do printf "%s\\n" "$(' + fname + ' "$x")"; done'
            r = subprocess.run([sh_bin, '-c', script], env=sh_env, capture_output=True,
                               encoding='utf-8', errors='replace')
            outs[label] = (r.stdout or '').splitlines()
        check(outs.get('mtun-xd') == ws and outs.get('install.sh') == ws,
              '版本归一行为：v/-rN/APK 预发布回读，两处口径一致',
              str(outs))
    check('norm_ver "$v"' in sbin_src and 'norm_ver "$(installed_pkg_ver 2>/dev/null)"' in sbin_src,
          'mtun-xd 读取包版本后统一走 norm_ver')
    check('cur=$(ver_base "$(installed_ver)")' in inst_src and
          'elif [ "$cur" = "$latest" ]' in inst_src and
          'gotver=$(ver_base "$(installed_ver)")' in inst_src,
          'install.sh 版本比较统一走 ver_base')

    # 旧日期→SemVer 首次迁移：opkg 必须显式允许降级；apk 本地包天然降级，走普通 add。
    legacy_fn = _shell_fn(inst_src, 'legacy_to_semver')
    opkg_fn = _shell_fn(inst_src, 'opkg_install_pkg')
    apk_fn = _shell_fn(inst_src, 'apk_install_pkg')
    check(all([legacy_fn, opkg_fn, apk_fn]), '能取出旧日期迁移判断与包安装命令辅助函数')
    if not sh_bin:
        check(False, '旧日期迁移命令选择断言未执行：找不到 sh，不能计为通过')
    elif not all([legacy_fn, opkg_fn, apk_fn]):
        check(False, '旧日期迁移命令选择断言未执行：辅助函数抽取失败，不能计为通过')
    else:
        cases = [
            ('2027.01.28', '1.0.1', True),
            ('2027.01.28-r1', '1.0.1', True),
            ('1.0.0', '1.0.1', False),
            ('1.0.0', '1.0.0', False),
            ('2027.01.28', '2027.01.29', False),
        ]
        helper_src = '\n'.join([base_fn, legacy_fn, opkg_fn, apk_fn])
        rows = '\n'.join('cur=%s; latest=%s; opkg_install_pkg /tmp/pkg; apk_install_pkg /tmp/pkg'
                         % (c, l) for c, l, _ in cases)
        script = helper_src + '\npm() { printf "%s\\n" "$*"; }\n' + rows + '\n'
        mig_env = dict(os.environ, PATH=os.path.dirname(sh_bin) + os.pathsep + os.environ.get('PATH', ''))
        r = subprocess.run([sh_bin, '-c', script], env=mig_env, capture_output=True,
                           encoding='utf-8', errors='replace')
        got_lines = (r.stdout or '').splitlines()
        want_lines = []
        for c, l, legacy in cases:
            want_lines.append('opkg install %s/tmp/pkg' % ('--force-downgrade ' if legacy else ''))
            want_lines.append('apk add --no-scripts --allow-untrusted %s/tmp/pkg'
                              % ('' if legacy else '--force-reinstall '))
        check(got_lines == want_lines, '旧日期→SemVer 迁移命令选择正确（opkg force-downgrade / apk 普通 add）',
              str(got_lines))
        check('legacy_to_semver()' in inst_src and
              'opkg install --force-downgrade' in inst_src and
              inst_src.count('opkg_install_pkg "$TMP/$FILE"') == 2 and
              inst_src.count('apk_install_pkg "$TMP/$FILE"') == 1,
              'opkg 两条安装分支均接入 --force-downgrade 迁移路径，apk 接入迁移 helper')
        check('安装失败（版本不一致：已装 $(installed_ver)，期望 $latest）' in inst_src,
              'opkg 安装后立即校验版本，拒绝静默继续半更新')

    # ── 发布工具：dist 自洽硬闸门 / CF 线上对账 / workflow 静态约定 ────────
    dist_gate = os.path.join(ROOT, 'tools', 'check-dist-consistency.py')
    cf_gate = os.path.join(ROOT, 'tools', 'check-cf-release.py')
    check(os.path.isfile(dist_gate) and os.path.isfile(cf_gate),
          '发布门禁脚本 check-dist-consistency.py / check-cf-release.py 存在')

    def run_tool(script, *args, timeout=30):
        return subprocess.run([sys.executable, script, *args], cwd=ROOT, capture_output=True,
                              encoding='utf-8', errors='replace', timeout=timeout)

    def _write(path, data, mode='wb'):
        with open(path, mode) as f:
            f.write(data)

    def _release_fixture(parent, version='9.9.9', prev='9.9.8'):
        root = os.path.join(parent, 'repo')
        dist = os.path.join(root, 'dist')
        os.makedirs(dist)
        os.makedirs(os.path.join(root, 'generator', 'deploy'))
        _write(os.path.join(root, 'install.sh'), b'#!/bin/sh\necho install-fixture\n')
        _write(os.path.join(root, 'generator', 'deploy', 'generator.sh'),
               b'#!/bin/sh\necho generator-fixture\n')
        pkgs = ['%s-%s.apk' % (NAME, version), '%s_%s_all.ipk' % (NAME, version),
                '%s-%s.apk' % (NAME, prev), '%s_%s_all.ipk' % (NAME, prev)]
        for i, n in enumerate(pkgs):
            _write(os.path.join(dist, n), ('fixture-pkg-%d-%s\n' % (i, n)).encode())
        shutil.copyfile(os.path.join(root, 'install.sh'), os.path.join(dist, 'install.sh'))
        shutil.copyfile(os.path.join(root, 'generator', 'deploy', 'generator.sh'),
                        os.path.join(dist, 'generator.sh'))
        _write(os.path.join(dist, 'latest.txt'), ('v%s\n' % version).encode())
        links = list(pkgs) + ['install.sh', 'generator.sh', 'latest.txt']
        html = '<html>' + ''.join('<a href="./%s">%s</a>' % (n, n) for n in links) + '</html>\n'
        _write(os.path.join(dist, 'index.html'), html.encode('utf-8'))
        files = sorted(f for f in os.listdir(dist) if f != 'SHA256SUMS')
        with open(os.path.join(dist, 'SHA256SUMS'), 'w', encoding='ascii', newline='\n') as f:
            for n in files:
                f.write('%s  %s\n' % (hashlib.sha256(open(os.path.join(dist, n), 'rb').read()).hexdigest(), n))
        return root, dist, pkgs

    td_gate = tempfile.mkdtemp(prefix='mtun-release-gates-')
    try:
        root, dist, pkgs = _release_fixture(os.path.join(td_gate, 'ok'))
        r = run_tool(dist_gate, '--root', root, '--version', 'v9.9.9')
        check(r.returncode == 0, 'dist 自洽闸门通过正常 dist', (r.stdout or '')[-200:])

        def _mut(label, fn):
            root2, dist2, pkgs2 = _release_fixture(os.path.join(td_gate, label))
            fn(root2, dist2, pkgs2)
            rr = run_tool(dist_gate, '--root', root2, '--version', 'v9.9.9')
            check(rr.returncode != 0, 'dist 自洽闸门拒绝：' + label, (rr.stdout or '')[-160:])

        _mut('latest-wrong', lambda r, d, p: _write(os.path.join(d, 'latest.txt'), b'v9.9.8\n'))
        _mut('missing-current-apk', lambda r, d, p: os.remove(os.path.join(d, p[0])))
        _mut('missing-prev-ipk', lambda r, d, p: os.remove(os.path.join(d, p[3])))
        _mut('sha-mismatch', lambda r, d, p: _write(os.path.join(d, p[0]), b'x', 'ab'))
        _mut('install-differs', lambda r, d, p: _write(os.path.join(r, 'install.sh'), b'# drift\n', 'ab'))
        _mut('generator-differs', lambda r, d, p: _write(os.path.join(d, 'generator.sh'), b'# drift\n', 'ab'))
        _mut('unlisted-file', lambda r, d, p: _write(os.path.join(d, 'stray.txt'), b'stray\n'))
        _mut('sha-entry-missing-file',
             lambda r, d, p: _write(os.path.join(d, 'SHA256SUMS'), ('0' * 64 + '  gone.bin\n').encode(), 'ab'))
        root_t, dist_t, pkgs_t = _release_fixture(os.path.join(td_gate, 'index-traversal'))
        _write(os.path.join(root_t, 'outside.apk'), b'outside-fixture\n')
        with open(os.path.join(dist_t, 'index.html'), 'ab') as f:
            f.write(b'<a href="../outside.apk">outside</a>\n')
        rr = run_tool(dist_gate, '--root', root_t, '--version', 'v9.9.9')
        check(rr.returncode != 0 and '越出 dist' in (rr.stdout or ''),
              'dist 自洽闸门拒绝：index.html 的 ../ 越界链接（目标存在也拒绝）',
              (rr.stdout or '')[-160:])

        import functools
        import http.server
        import threading

        class _QuietHandler(http.server.SimpleHTTPRequestHandler):
            def log_message(self, *args):
                pass

        def _run_cf(local_dist, serve_dist, timeout='1.5'):
            srv = http.server.ThreadingHTTPServer(
                ('127.0.0.1', 0), functools.partial(_QuietHandler, directory=serve_dist))
            th = threading.Thread(target=srv.serve_forever, daemon=True)
            th.start()
            try:
                return run_tool(cf_gate, '--dist', local_dist, '--version', 'v9.9.9',
                                '--base-url', 'http://127.0.0.1:%d' % srv.server_address[1],
                                '--timeout', timeout, '--interval', '0.2', timeout=20)
            finally:
                srv.shutdown()
                srv.server_close()
                th.join(timeout=3)

        root, dist, pkgs = _release_fixture(os.path.join(td_gate, 'cf-ok'))
        r = _run_cf(dist, dist)
        check(r.returncode == 0 and 'CF 线上对账通过' in (r.stdout or ''),
              'CF 对账工具通过 latest / SHA / 核心包 / install.sh 一致', (r.stdout or '')[-200:])

        root, dist, pkgs = _release_fixture(os.path.join(td_gate, 'cf-r1'))
        with open(os.path.join(dist, 'SHA256SUMS'), 'a', encoding='ascii', newline='\n') as f:
            f.write('%s  %s\n' % ('a' * 64, 'luci-app-mtun-xd-9.9.9-r1.apk'))
            f.write('%s  %s\n' % ('b' * 64, 'luci-app-mtun-xd_9.9.9-r1_all.ipk'))
        r = _run_cf(dist, dist)
        check(r.returncode == 0 and 'CF 线上对账通过' in (r.stdout or ''),
              'CF 对账忽略 manifest 中的 -r1 固件包且不要求其文件存在',
              (r.stdout or '')[-200:])

        root, dist, pkgs = _release_fixture(os.path.join(td_gate, 'cf-latest'))
        serve = os.path.join(td_gate, 'cf-latest-serve')
        shutil.copytree(dist, serve)
        _write(os.path.join(serve, 'latest.txt'), b'v9.9.8\n')
        r = _run_cf(dist, serve, timeout='0.8')
        check(r.returncode != 0 and 'CF 线上对账超时' in (r.stdout or '') and 'latest.txt' in (r.stdout or ''),
              'CF 对账工具对 latest 不一致超时失败', (r.stdout or '')[-200:])

        root, dist, pkgs = _release_fixture(os.path.join(td_gate, 'cf-pkg'))
        serve = os.path.join(td_gate, 'cf-pkg-serve')
        shutil.copytree(dist, serve)
        _write(os.path.join(serve, pkgs[0]), b'corrupt\n', 'ab')
        r = _run_cf(dist, serve, timeout='0.8')
        check(r.returncode != 0 and '摘要不一致' in (r.stdout or ''),
              'CF 对账工具对核心包摘要不一致超时失败', (r.stdout or '')[-200:])
    finally:
        shutil.rmtree(td_gate, ignore_errors=True)

    wf = open(os.path.join(ROOT, '.github', 'workflows', 'release.yml'), encoding='utf-8').read()
    required_wf = [
        'node tools/check-docs-consistency.mjs',
        'sh tests/test_compat_env.sh',
        'sh tests/test_apply_revision.sh',
        'sh tools/check-test-env.sh',
        'python3 tools/sync-lock.py --check',
        'git diff --check',
        'python3 tools/check-dist-consistency.py',
        'python3 tools/check-cf-release.py',
    ]
    check(all(x in wf for x in required_wf),
          'release.yml 接入全部发布前检查与 dist/CF 硬闸门',
          ','.join(x for x in required_wf if x not in wf))
    i_gate = wf.find('python3 tools/check-dist-consistency.py')
    i_commit = wf.find('name: 提交 dist 和 install.sh')
    i_release = wf.find('name: 建 GitHub Release')
    i_cf = wf.find('python3 tools/check-cf-release.py')
    i_tg = wf.find('name: 通知 Telegram 群')
    check(0 <= i_gate < i_commit < i_release < i_cf < i_tg,
          'release.yml 顺序：dist 自洽 → 提交 dist → Release → CF 对账 → Telegram',
          '%s/%s/%s/%s/%s' % (i_gate, i_commit, i_release, i_cf, i_tg))
    cl_path = os.path.join(ROOT, 'docs', 'RELEASE-CHECKLIST.md')
    cl = open(cl_path, encoding='utf-8').read() if os.path.exists(cl_path) else ''
    check(all(('## %d.' % i) in cl for i in range(9)),
          'RELEASE-CHECKLIST.md 是覆盖 0–8 节的完整发版 SOP')
    rel_path = os.path.join(ROOT, 'docs-site', 'reference', 'release.md')
    rel_md = open(rel_path, encoding='utf-8').read() if os.path.exists(rel_path) else ''
    check('RELEASE-CHECKLIST.md' in rel_md and '首个 SemVer' in rel_md,
          'docs-site/reference/release.md 链接唯一权威清单并统一旧日期迁移表述')
    ci_wf = open(os.path.join(ROOT, '.github', 'workflows', 'ci.yml'), encoding='utf-8').read()
    check(os.path.isfile(os.path.join(ROOT, 'tests', 'test_release_gates.py'))
          and 'tests/test_release_gates.py' in wf
          and 'tests/test_release_gates.py' in ci_wf
          and 'tests/test_release_gates.py' in cl
          and '仅用于同版本半发布补齐' in wf
          and '人工补 Release' not in wf
          and '版本已发布时仍强制重跑一次' not in wf
          and '只有 `force=true` 允许对已存在 dist/Release 的同一版本重跑' not in cl,
          '发布状态机回归接入 CI/发布门禁；force 描述与半发布口径已更新')

    def _wf_job_block(src, job_name):
        lines = src.splitlines()
        try:
            i = next(k for k, line in enumerate(lines) if line.rstrip() == 'jobs:')
        except StopIteration:
            return ''
        i += 1
        job_rx = re.compile(r'^  ([A-Za-z0-9_-]+):\s*$')
        while i < len(lines):
            m = job_rx.match(lines[i])
            if not m:
                i += 1
                continue
            j = i + 1
            while j < len(lines) and not job_rx.match(lines[j]):
                j += 1
            if m.group(1) == job_name:
                return '\n'.join(lines[i:j])
            i = j
        return ''

    ci_test_job = _wf_job_block(ci_wf, 'test')
    rel_test_job = _wf_job_block(wf, 'test')
    ci_entries = sorted(set(
        re.findall(r'tests/[A-Za-z0-9_]+\.sh', ci_test_job)
        + re.findall(r'generator/tests/[A-Za-z0-9_./-]+\.sh', ci_test_job)
        + re.findall(r'worker/test\.mjs', ci_test_job)
        + re.findall(r'scripts/make-router-kit\.mjs', ci_test_job)
        + re.findall(r'tests/test_[A-Za-z0-9_]+\.py', ci_test_job)
    ))
    publish_job = _wf_job_block(wf, 'publish')
    kit_src = open(os.path.join(ROOT, 'generator', 'scripts', 'make-router-kit.mjs'),
                   encoding='utf-8').read()
    i_kit_publish = publish_job.find('KIT_PUBLISH_FROM_OUT')
    i_kit_dist = publish_job.find('check-kit-dist.py')
    i_dist_gate = publish_job.find('check-dist-consistency.py')
    i_dist_push = publish_job.find('git push')
    i_base_cap = publish_job.find('capture-pre-upload-state.py')
    i_base_art = publish_job.find('upload-artifact@v4')
    capture_tool_ok = os.path.isfile(
        os.path.join(ROOT, 'tools', 'capture-pre-upload-state.py'))

    def _step_block(start_marker):
        s = publish_job.find(start_marker)
        if s < 0:
            return ''
        e = publish_job.find('\n      - name:', s + len(start_marker))
        return publish_job[s:e if e > s else len(publish_job)]

    base_cap_step = _step_block('- name: 采集发布前线上基线')
    base_art_step = _step_block('- name: 保存发布前基线 artifact')
    kit_up_step = _step_block('- name: 上传同一批 kit 字节到 genkit')

    def _step_bounds(start_marker):
        s = publish_job.find(start_marker)
        if s <= 0:
            return False
        e = publish_job.find('\n      - name:', s + len(start_marker))
        return e > s

    step_bounds_ok = all(_step_bounds(marker) for marker in (
        '- name: 采集发布前线上基线',
        '- name: 保存发布前基线 artifact',
        '- name: 上传同一批 kit 字节到 genkit',
    ))

    def _step_if(step):
        match = re.search(r'(?m)^        if:\s*(.+?)\s*$', step)
        return match.group(1) if match else None

    base_cap_if = _step_if(base_cap_step)
    base_art_if = _step_if(base_art_step)
    kit_up_if = _step_if(kit_up_step)

    check(bool(ci_test_job) and bool(rel_test_job) and bool(ci_entries)
          and all(e in rel_test_job for e in ci_entries)
          and 'openwrt/rootfs' in ci_test_job and 'openwrt/rootfs' in rel_test_job
          and 'sh -n generator/deploy/mihomo-sub' in rel_test_job
          and 'tests/test_release_gates.py' in rel_test_job
          and 'tests/test_package.py' in rel_test_job
          and 'KIT_PUBLISH_FROM_OUT' in kit_src
          and capture_tool_ok
          and 0 <= i_dist_gate < i_kit_publish
          and 0 <= i_kit_dist < i_kit_publish
          and 0 <= i_kit_dist < i_base_cap < i_base_art < i_kit_publish
          and i_kit_publish < i_dist_push
          and '--expected-main-sha' in publish_job
          and 'if-no-files-found: error' in publish_job
          and step_bounds_ok
          and base_cap_step.startswith('- name: 采集发布前线上基线')
          and base_art_step.startswith('- name: 保存发布前基线 artifact')
          and kit_up_step.startswith('- name: 上传同一批 kit 字节到 genkit')
          and base_cap_if is None
          and base_art_if == 'always()'
          and kit_up_if is None
          and 'capture-pre-upload-state.py' in base_cap_step
          and '--expected-main-sha' in base_cap_step
          and 'actions/upload-artifact@v4' in base_art_step
          and 'if-no-files-found: error' in base_art_step
          and 'KIT_PUBLISH_FROM_OUT' in kit_up_step
          and 'PRE_ARGS' in publish_job,
          'release.yml test job 自含 ci.yml test job 全部必跑脚本与 rootfs DoH 校验',
          'missing=%s; kit_order=%s/%s/%s/%s; baseline_order=%s/%s/%s; '
          'step_if=%r/%r/%r; bounds=%s' % (
              ','.join(e for e in ci_entries if e not in rel_test_job),
              i_dist_gate, i_kit_dist, i_kit_publish, i_dist_push,
              i_kit_dist, i_base_cap, i_base_art,
              base_cap_if, base_art_if, kit_up_if, step_bounds_ok))

    # ── 可复现：同源码连造两次字节一致 ──────────────────────────────────────
    if not no_build:
        h1 = hashlib.sha256(open(ipk, 'rb').read()).hexdigest()
        build()
        h2 = hashlib.sha256(open(ipk, 'rb').read()).hexdigest()
        check(h1 == h2, '连造两次字节完全一致', '%s vs %s' % (h1[:12], h2[:12]))

    for line in notes:
        print(line)
    if fails:
        print('\n✘ 打包自检失败 %d 项：' % len(fails))
        for f in fails:
            print('  · %s' % f)
        return 1
    print('\n✔ 打包自检通过（%d 项）' % len(notes))
    # 自检过程自己打的包别留在仓库根（.gitignore 挡得住提交，挡不住它一直躺着）
    if created_pkg and os.path.exists(ipk):
        try:
            os.remove(ipk)
        except OSError:
            pass
    return 0


if __name__ == '__main__':
    try:
        sys.stdout.reconfigure(encoding='utf-8')
    except Exception:
        pass
    sys.exit(main())
