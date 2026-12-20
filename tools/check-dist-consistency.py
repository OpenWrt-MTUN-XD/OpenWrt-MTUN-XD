#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""dist/ 自洽硬闸门 —— release workflow 在提交 dist 前必须通过。

用法：
    python3 tools/check-dist-consistency.py --version vX.Y.Z
    python3 tools/check-dist-consistency.py --root . --dist dist --version vX.Y.Z

检查项：
  1. dist/latest.txt == v<version>（默认取 latest.txt 自身）
  2. dist/index.html 的每个本地链接都在 dist 目录内且存在（realpath/commonpath 防 ../ 越界）；
     当前版本 APK/IPK 必须存在且被引用
  3. SHA256SUMS 与 dist 中除自身外的全部常规文件逐字节一致（双向：不缺、不多、不重复）
  4. dist/install.sh 与仓库根 install.sh 字节一致
  5. dist/generator.sh 与 generator/deploy/generator.sh 字节一致

只读；不改任何文件。退出码：0 通过，1 失败，2 参数错误。
"""
import argparse
import hashlib
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LINK_RE = re.compile(r'''href\s*=\s*["']([^"']+)["']''', re.I)
SHA_LINE_RE = re.compile(r'^([0-9a-f]{64})  (.+)$')


def norm_version(v):
    v = str(v or '').strip()
    return v[1:] if v.startswith('v') else v


def read_bytes(path):
    with open(path, 'rb') as f:
        return f.read()


def check(root, dist=None, version=None):
    """返回 (errors, notes)。root 为仓库根，dist 默认 root/dist。"""
    root = os.path.abspath(root)
    dist = os.path.abspath(dist or os.path.join(root, 'dist'))
    errors, notes = [], []

    def ok(msg, detail=''):
        notes.append('  ✔ ' + msg + (('（%s）' % detail) if detail else ''))

    def bad(msg, detail=''):
        errors.append(msg + (('（%s）' % detail) if detail else ''))

    if not os.path.isdir(dist):
        return ['dist 目录不存在：%s' % dist], notes

    # 1) latest.txt 与预期版本
    latest_path = os.path.join(dist, 'latest.txt')
    latest = ''
    if not os.path.isfile(latest_path):
        bad('dist/latest.txt 不存在')
    else:
        latest = read_bytes(latest_path).decode('utf-8', 'replace').strip()
        if not latest:
            bad('dist/latest.txt 为空')
        elif version:
            want = 'v' + norm_version(version)
            if latest != want:
                bad('dist/latest.txt 与预期版本不一致', '%s != %s' % (latest, want))
            else:
                ok('dist/latest.txt == %s' % want)
        else:
            ok('dist/latest.txt = %s' % latest)
    effective = norm_version(version or latest)
    if not effective:
        bad('无法确定目标版本（latest.txt 为空且未传 --version）')

    # 2) index.html 本地链接 + 当前版本包
    index_path = os.path.join(dist, 'index.html')
    if not os.path.isfile(index_path):
        bad('dist/index.html 不存在')
    else:
        html = read_bytes(index_path).decode('utf-8', 'replace')
        local_links = []
        unsafe_links = []
        dist_real = os.path.realpath(dist)
        for raw in LINK_RE.findall(html):
            href = raw.strip()
            if not href or href.startswith(('#', 'http://', 'https://', 'mailto:', 'data:', '//')):
                continue
            rel = href.split('#', 1)[0].split('?', 1)[0]
            while rel.startswith('./'):
                rel = rel[2:]
            if not rel:
                continue
            if rel.startswith('/') or os.path.isabs(rel) or re.match(r'^[A-Za-z]:[\\/]', rel):
                unsafe_links.append(rel)
                continue
            target = os.path.realpath(os.path.join(dist, rel))
            try:
                inside = (os.path.normcase(os.path.commonpath([dist_real, target])) ==
                          os.path.normcase(dist_real))
            except ValueError:
                inside = False
            if not inside:
                unsafe_links.append(rel)
            else:
                local_links.append(rel)
        if unsafe_links:
            bad('dist/index.html 存在越出 dist 的本地链接', ','.join(sorted(set(unsafe_links))[:8]))
        uniq = sorted(set(local_links))
        missing_links = [x for x in uniq if not os.path.isfile(os.path.join(dist, x))]
        if missing_links:
            bad('dist/index.html 存在悬空本地链接', ','.join(missing_links[:8]))
        else:
            ok('dist/index.html 本地链接全部存在', '%d 个' % len(uniq))
        pkg_links = {x for x in uniq if x.startswith('luci-app-mtun-xd')}
        if effective:
            need = {'luci-app-mtun-xd-%s.apk' % effective,
                    'luci-app-mtun-xd_%s_all.ipk' % effective}
            missing_current = sorted(n for n in need if n not in pkg_links or
                                     not os.path.isfile(os.path.join(dist, n)))
            if missing_current:
                bad('当前版本 APK/IPK 缺失或未被 index.html 引用', ','.join(missing_current))
            else:
                ok('当前版本 APK/IPK 存在且被 index.html 引用', effective)
        missing_pkgs = sorted(x for x in pkg_links if not os.path.isfile(os.path.join(dist, x)))
        if missing_pkgs:
            bad('dist/index.html 引用的包文件不存在', ','.join(missing_pkgs[:8]))
        elif pkg_links:
            ok('dist/index.html 引用的包文件都存在', '%d 个' % len(pkg_links))

    # 3) SHA256SUMS 全量校验
    sums_path = os.path.join(dist, 'SHA256SUMS')
    actual_files = sorted(f for f in os.listdir(dist)
                          if f != 'SHA256SUMS' and os.path.isfile(os.path.join(dist, f)))
    if not os.path.isfile(sums_path):
        bad('dist/SHA256SUMS 不存在')
    else:
        entries, dup = {}, []
        for lineno, raw in enumerate(read_bytes(sums_path).decode('utf-8', 'replace').splitlines(), 1):
            if not raw.strip():
                continue
            m = SHA_LINE_RE.match(raw)
            if not m:
                bad('SHA256SUMS 行格式错误', 'line %d' % lineno)
                continue
            h, name = m.group(1), m.group(2)
            if name in entries:
                dup.append(name)
            entries[name] = h
        if dup:
            bad('SHA256SUMS 有重复条目', ','.join(sorted(set(dup))[:8]))
        for name in sorted(set(entries) | set(actual_files)):
            path = os.path.join(dist, name)
            if name not in actual_files:
                bad('SHA256SUMS 条目对应文件不存在', name)
            elif name not in entries:
                bad('dist 文件未被 SHA256SUMS 收录', name)
            elif hashlib.sha256(read_bytes(path)).hexdigest() != entries[name]:
                bad('SHA256SUMS 校验失败', name)
        if not errors:
            ok('SHA256SUMS 全量校验通过', '%d 个文件' % len(actual_files))

    # 4) install.sh 同源
    src_install = os.path.join(root, 'install.sh')
    dst_install = os.path.join(dist, 'install.sh')
    if not os.path.isfile(dst_install) or not os.path.isfile(src_install):
        bad('install.sh 缺失', 'dist/install.sh 或根 install.sh')
    elif read_bytes(src_install) != read_bytes(dst_install):
        bad('dist/install.sh 与根 install.sh 不一致')
    else:
        ok('dist/install.sh 与根 install.sh 字节一致')

    # 5) generator.sh 同源
    src_gen = os.path.join(root, 'generator', 'deploy', 'generator.sh')
    dst_gen = os.path.join(dist, 'generator.sh')
    if not os.path.isfile(dst_gen) or not os.path.isfile(src_gen):
        bad('generator.sh 缺失', 'dist/generator.sh 或 generator/deploy/generator.sh')
    elif read_bytes(src_gen) != read_bytes(dst_gen):
        bad('dist/generator.sh 与 generator/deploy/generator.sh 不一致')
    else:
        ok('dist/generator.sh 与源码一致')

    return errors, notes


def main():
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors='replace')
        except Exception:
            pass
    ap = argparse.ArgumentParser(description='dist/ 自洽硬闸门')
    ap.add_argument('--root', default=ROOT, help='仓库根目录（默认脚本所在仓库）')
    ap.add_argument('--dist', default=None, help='dist 目录（默认 <root>/dist）')
    ap.add_argument('--version', default=None, help='期望版本，vX.Y.Z 或 X.Y.Z')
    args = ap.parse_args()
    errors, notes = check(args.root, args.dist, args.version)
    for line in notes:
        print(line)
    if errors:
        print('\n✘ dist 自洽检查失败（%d 项）：' % len(errors))
        for e in errors:
            print('  · ' + e)
        return 1
    print('\n✔ dist 自洽检查通过')
    return 0


if __name__ == '__main__':
    sys.exit(main())
