#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CF 线上对账 —— release workflow 在发布后、Telegram 前无条件执行。

用法：
    python3 tools/check-cf-release.py --version vX.Y.Z
    python3 tools/check-cf-release.py --dist dist --version vX.Y.Z --timeout 300 --interval 10

轮询直到全部一致或超时（退出码 1）：
  · CF latest.txt == v<version>
  · CF SHA256SUMS == dist/SHA256SUMS
  · dist 中所有 SemVer 核心包（当前 1.x）的 CF 实际字节 SHA-256 与清单一致
  · CF install.sh == dist/install.sh（SHA-256 与清单一致）
只读；不修改任何文件。
"""
import argparse
import hashlib
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_CF = 'https://mtun-xd.wxcircle.top'
PKG_APK_RE = re.compile(r'^luci-app-mtun-xd-(.+)\.apk$')
PKG_IPK_RE = re.compile(r'^luci-app-mtun-xd_(.+)_all\.ipk$')
SEMVER_RE = re.compile(r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-(?:alpha|beta|rc)\.\d+)?$')


def norm_version(v):
    v = str(v or '').strip()
    return v[1:] if v.startswith('v') else v


def read_bytes(path):
    with open(path, 'rb') as f:
        return f.read()


def parse_sums(raw):
    sums = {}
    for line in raw.decode('utf-8', 'replace').splitlines():
        if not line.strip():
            continue
        parts = line.split('  ', 1)
        if len(parts) == 2 and re.match(r'^[0-9a-f]{64}$', parts[0]):
            sums[parts[1]] = parts[0]
    return sums


def core_packages(manifest):
    """SemVer 核心包：只匹配正式版或项目支持的 alpha.N / beta.N / rc.N 预发布。

    日期版本、-r1 固件集成包（luci-app-mtun-xd-<版本>-r1.apk /
    luci-app-mtun-xd_<版本>-r1_all.ipk）都不纳入 CF 对账的核心包集合。
    """
    out = []
    for name in manifest:
        m = PKG_APK_RE.match(name) or PKG_IPK_RE.match(name)
        if m and SEMVER_RE.match(m.group(1)):
            out.append(name)
    return sorted(out)


def fetch(base, name, timeout):
    url = base.rstrip('/') + '/' + urllib.parse.quote(name)
    req = urllib.request.Request(url, headers={
        'User-Agent': 'mtun-xd-cf-release-check',
        'Cache-Control': 'no-cache',
        'Pragma': 'no-cache',
        'Accept': '*/*',
    })
    with urllib.request.urlopen(req, timeout=timeout) as f:
        return f.read()


def main():
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors='replace')
        except Exception:
            pass
    ap = argparse.ArgumentParser(description='CF 线上对账')
    ap.add_argument('--dist', default=os.path.join(ROOT, 'dist'))
    ap.add_argument('--version', default=None, help='目标版本 vX.Y.Z（默认取 dist/latest.txt）')
    ap.add_argument('--base-url', default=DEFAULT_CF)
    ap.add_argument('--timeout', type=float, default=300.0, help='总超时秒数（默认 300）')
    ap.add_argument('--interval', type=float, default=10.0, help='轮询间隔秒数（默认 10）')
    args = ap.parse_args()

    dist = os.path.abspath(args.dist)
    latest_path = os.path.join(dist, 'latest.txt')
    sums_path = os.path.join(dist, 'SHA256SUMS')
    if not os.path.isfile(latest_path) or not os.path.isfile(sums_path):
        print('✘ 本地 dist 缺少 latest.txt 或 SHA256SUMS：%s' % dist)
        return 1
    local_latest = read_bytes(latest_path).decode('utf-8', 'replace').strip()
    local_sums = read_bytes(sums_path)
    manifest = parse_sums(local_sums)
    target = 'v' + norm_version(args.version or local_latest)
    if local_latest != target:
        print('✘ 本地 dist/latest.txt=%s 与目标版本 %s 不一致（先确认 dist 已由 build.py dist 生成）' %
              (local_latest, target))
        return 1
    packages = core_packages(manifest)
    need_names = ['luci-app-mtun-xd-%s.apk' % norm_version(target),
                  'luci-app-mtun-xd_%s_all.ipk' % norm_version(target)]
    missing_local = [n for n in need_names if n not in manifest or n not in packages]
    if missing_local:
        print('✘ 本地 SHA256SUMS 缺当前版本核心包：%s' % ','.join(missing_local))
        return 1
    if 'install.sh' not in manifest:
        print('✘ 本地 SHA256SUMS 没有 install.sh 条目')
        return 1
    print('本地 dist: latest=%s，SemVer 核心包=%s，install.sh 已登记' %
          (local_latest, ','.join(packages)), flush=True)

    deadline = time.monotonic() + max(0.1, args.timeout)
    last = []
    poll = 0
    while True:
        poll += 1
        problems = []
        try:
            cf_latest = fetch(args.base_url, 'latest.txt', timeout=30).decode('utf-8', 'replace').strip()
            if cf_latest != target:
                problems.append('latest.txt=%s（期望 %s）' % (cf_latest or '空', target))
            cf_sums = fetch(args.base_url, 'SHA256SUMS', timeout=30)
            if cf_sums != local_sums:
                problems.append('SHA256SUMS 与 dist 不一致')
            if not problems:
                for name in packages + ['install.sh']:
                    data = fetch(args.base_url, name, timeout=120)
                    got = hashlib.sha256(data).hexdigest()
                    if got != manifest[name]:
                        problems.append('%s 摘要不一致（CF %s / dist %s）' %
                                        (name, got[:12], manifest[name][:12]))
        except Exception as exc:
            problems.append('%s: %s' % (type(exc).__name__, str(exc)[:120]))
        if not problems:
            print('CF poll %d: latest=%s、SHA256SUMS、%d 个核心包、install.sh 全部一致' %
                  (poll, target, len(packages)), flush=True)
            print('✔ CF 线上对账通过（%s / SHA256SUMS / %d 个 SemVer 核心包 / install.sh）' %
                  (target, len(packages)))
            return 0
        if problems != last:
            print('CF poll %d: %s' % (poll, '；'.join(problems)), flush=True)
            last = problems
        if time.monotonic() >= deadline:
            print('✘ CF 线上对账超时（%.0fs）：%s' % (args.timeout, '；'.join(problems)))
            return 1
        time.sleep(max(0.05, min(args.interval, max(0.05, deadline - time.monotonic()))))


if __name__ == '__main__':
    sys.exit(main())
