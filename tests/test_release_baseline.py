#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""tools/check-release-baseline.py 的离线回归。

不访问真实 GitHub：Release/Contents API 由本机 ThreadingHTTPServer 提供，
远端 tag 由临时 git 仓库经真实 `git ls-remote --tags` 读取。比较逻辑用
函数级 mock 覆盖，另用真实 Python 子进程跑 snapshot / verify 端到端。
"""

import contextlib
import copy
import hashlib
import importlib.util
import io
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / 'tools' / 'check-release-baseline.py'
REPO = 'OpenWrt-MTUN-XD/OpenWrt-MTUN-XD'
NEW_TAG = 'v1.2.5'


def load_tool():
    spec = importlib.util.spec_from_file_location('mtun_check_release_baseline', str(TOOL))
    if spec is None or spec.loader is None:
        raise SystemExit('无法加载 %s' % TOOL)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


tool = load_tool()
results = []


def expect(label, cond, detail=''):
    results.append((label, bool(cond)))
    if cond:
        print('  ✔ ' + label)
    else:
        print('  ✘ ' + label + ((' | ' + str(detail)[:700]) if detail else ''))


def h(n):
    return '%064x' % n


def asset(name, digest_seed, size):
    return {'name': name, 'digest': 'sha256:' + h(digest_seed), 'size': size}


BASE_RELEASE_RAW = {
    'tag_name': 'v1.2.4',
    'published_at': '2026-12-27T08:28:40Z',
    'draft': False,
    'prerelease': False,
    'body': '## 更新内容\n\n- 稳定发布：中文正文\n',
    'assets': [
        asset('luci-app-mtun-xd_1.2.4_all.ipk', 11, 110077),
        asset('luci-app-mtun-xd_1.2.4-r1_all.ipk', 12, 84862),
        asset('luci-app-mtun-xd-1.2.4.apk', 13, 109034),
        asset('luci-app-mtun-xd-1.2.4-r1.apk', 14, 84009),
        asset('说明-中文.txt', 15, 1234),
    ],
}
BASE_RELEASE = tool.normalize_release(copy.deepcopy(BASE_RELEASE_RAW))

BASE_TAGS = {
    'refs/tags/v1.2.0': '1' * 40,
    'refs/tags/v1.2.2': '2' * 40,
    'refs/tags/v1.2.3': '3' * 40,
    'refs/tags/v1.2.3^{}': '4' * 40,
    'refs/tags/v1.2.4': '5' * 40,
    'refs/tags/v1.2.4^{}': '6' * 40,
}
NEW_TAG_TAGS = {
    'refs/tags/v1.2.5': '7' * 40,
    'refs/tags/v1.2.5^{}': '8' * 40,
}
TAGS_WITH_NEW = dict(BASE_TAGS)
TAGS_WITH_NEW.update(NEW_TAG_TAGS)

BASE_SUMS = {
    'generator.sh': h(1),
    'index.html': h(2),
    'install.sh': h(3),
    'latest.txt': h(4),
    'luci-app-mtun-xd_1.2.2_all.ipk': h(5),
    'luci-app-mtun-xd-1.2.2.apk': h(6),
    'luci-app-mtun-xd_1.2.3_all.ipk': h(7),
    'luci-app-mtun-xd-1.2.3.apk': h(8),
    'luci-app-mtun-xd_1.2.4_all.ipk': h(9),
    'luci-app-mtun-xd_1.2.4-r1_all.ipk': h(10),
    'luci-app-mtun-xd-1.2.4.apk': h(16),
    'luci-app-mtun-xd-1.2.4-r1.apk': h(17),
    'mihomo-deploy.tar.gz': h(18),
    'mihomo-deploy.zip': h(19),
}

# 发布后的 main：1.2.4 四个保留包原样保留；更早的 1.2.2 / 1.2.3 被轮换移除；
# 未版本化 kit 哈希变化；新增 1.2.5 包。kit 不参与旧包保留比对。
CURRENT_SUMS = {k: v for k, v in BASE_SUMS.items() if '1.2.4' in k}
CURRENT_SUMS.update({
    'generator.sh': h(21),
    'index.html': h(22),
    'install.sh': h(23),
    'latest.txt': h(24),
    'luci-app-mtun-xd_1.2.5_all.ipk': h(31),
    'luci-app-mtun-xd_1.2.5-r1_all.ipk': h(32),
    'luci-app-mtun-xd-1.2.5.apk': h(33),
    'luci-app-mtun-xd-1.2.5-r1.apk': h(34),
    'mihomo-deploy.tar.gz': h(25),
    'mihomo-deploy.zip': h(26),
})


def sums_text(mapping):
    return ''.join('%s  %s\n' % (mapping[name], name) for name in sorted(mapping))


BASE_SUMS_TEXT = sums_text(BASE_SUMS)
CURRENT_SUMS_TEXT = sums_text(CURRENT_SUMS)
BASE_RETAINED = sorted(name for name in BASE_SUMS if '1.2.4' in name)


def baseline_fixture():
    return {
        'repo': REPO,
        'remote': 'origin',
        'prev_tag': 'v1.2.4',
        'tags': copy.deepcopy(BASE_TAGS),
        'prev_release': copy.deepcopy(BASE_RELEASE),
        'baseline_latest_txt': 'v1.2.4',
        'sha256sums': copy.deepcopy(BASE_SUMS),
    }


def release_with(**changes):
    raw = copy.deepcopy(BASE_RELEASE_RAW)
    raw.update(changes)
    return tool.normalize_release(raw)


def run_verify(tags=None, release=None, latest=None, sums=None, new_tag=NEW_TAG,
               baseline=None):
    """在函数级 mock 掉网络与 git，只跑 verify_baseline 的比较逻辑。"""
    tags = TAGS_WITH_NEW if tags is None else tags
    release = BASE_RELEASE if release is None else release
    latest = 'v1.2.5\n' if latest is None else latest
    sums = CURRENT_SUMS_TEXT if sums is None else sums
    baseline = baseline_fixture() if baseline is None else baseline

    def fake_contents(repo, path):
        if path == 'dist/latest.txt':
            return latest
        if path == 'dist/SHA256SUMS':
            return sums
        raise AssertionError('unexpected contents path: %s' % path)

    buf = io.StringIO()
    with mock.patch.object(tool, 'remote_tags', return_value=dict(tags)), \
            mock.patch.object(tool, 'fetch_release', return_value=copy.deepcopy(release)), \
            mock.patch.object(tool, 'fetch_contents', side_effect=fake_contents):
        try:
            with contextlib.redirect_stdout(buf):
                rc = tool.verify_baseline(baseline, REPO, 'origin', new_tag)
            return True, rc, buf.getvalue(), ''
        except tool.BaselineError as e:
            return False, None, buf.getvalue(), str(e)


def verify_case(label, want_ok, contains=(), **kwargs):
    ok, rc, out, err = run_verify(**kwargs)
    if want_ok:
        passed = (ok and rc == 0 and out.strip().splitlines()[-1:] == [tool.SUCCESS_MSG]
                  and not err)
    else:
        passed = ((not ok) and bool(err) and all(s in err for s in contains)
                  and tool.SUCCESS_MSG not in out)
    expect(label, passed, 'ok=%r rc=%r err=%r out=%r' % (ok, rc, err[:400], out[:200]))


class QuietServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def handle_error(self, request, client_address):
        pass


class MockGitHub:
    """本地 Release / Contents API mock；所有请求都留在 127.0.0.1。"""

    def __init__(self):
        self.releases = {}
        self.contents = {}
        self.release_errors = {}
        self.contents_errors = {}
        self.bad_json_tags = set()
        self.drop = False
        self.all_error = 0
        self.requests = []
        self.lock = threading.Lock()
        self.httpd = None
        self.thread = None

    def start(self):
        state = self

        class Handler(BaseHTTPRequestHandler):
            server_version = 'mtun-mock-github/1.0'
            protocol_version = 'HTTP/1.1'

            def log_message(self, *args):
                pass

            def _send(self, status, payload, content_type='application/json; charset=utf-8'):
                data = payload if isinstance(payload, bytes) else payload.encode('utf-8')
                self.send_response(status)
                self.send_header('Content-Type', content_type)
                self.send_header('Content-Length', str(len(data)))
                self.end_headers()
                try:
                    self.wfile.write(data)
                except (BrokenPipeError, ConnectionResetError):
                    pass

            def do_GET(self):
                parsed = urllib.parse.urlsplit(self.path)
                path = urllib.parse.unquote(parsed.path)
                query = urllib.parse.parse_qs(parsed.query)
                with state.lock:
                    state.requests.append({
                        'path': path,
                        'query': query,
                        'headers': {k.lower(): v for k, v in self.headers.items()},
                    })
                if state.drop:
                    self.close_connection = True
                    try:
                        self.connection.shutdown(socket.SHUT_RDWR)
                    except OSError:
                        pass
                    try:
                        self.connection.close()
                    except OSError:
                        pass
                    return

                m = re.match(r'^/repos/([^/]+/[^/]+)/releases/tags/(.+)$', path)
                if m:
                    tag = m.group(2)
                    status = state.release_errors.get(tag) or state.all_error
                    if status:
                        self._send(status, json.dumps({'message': 'injected error'}))
                    elif tag in state.bad_json_tags:
                        self._send(200, b'{not-json')
                    elif tag not in state.releases:
                        self._send(404, json.dumps({'message': 'Not Found'}))
                    else:
                        self._send(200, json.dumps(state.releases[tag], ensure_ascii=False))
                    return

                m = re.match(r'^/repos/([^/]+/[^/]+)/contents/(.+)$', path)
                if m:
                    rel = m.group(2)
                    status = state.contents_errors.get(rel) or state.all_error
                    if status:
                        self._send(status, json.dumps({'message': 'injected error'}))
                    elif rel not in state.contents:
                        self._send(404, json.dumps({'message': 'Not Found'}))
                    else:
                        self._send(200, state.contents[rel], 'application/octet-stream')
                    return

                self._send(404, json.dumps({'message': 'Not Found'}))

        self.httpd = QuietServer(('127.0.0.1', 0), Handler)
        self.httpd.mock = self
        self.thread = threading.Thread(
            target=self.httpd.serve_forever, kwargs={'poll_interval': 0.05}, daemon=True)
        self.thread.start()
        return self

    @property
    def base_url(self):
        return 'http://127.0.0.1:%d' % self.httpd.server_address[1]

    def stop(self):
        if self.httpd is not None:
            self.httpd.shutdown()
            self.httpd.server_close()
            if self.thread is not None:
                self.thread.join(timeout=5)


ENV_KEYS = (
    'GITHUB_API_BASE', 'GH_TOKEN', 'GITHUB_TOKEN', 'NO_PROXY', 'no_proxy',
    'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy',
)


@contextlib.contextmanager
def local_env(base_url, token=None):
    saved = {k: os.environ.get(k) for k in ENV_KEYS}
    for k in ENV_KEYS:
        os.environ.pop(k, None)
    os.environ['GITHUB_API_BASE'] = base_url
    os.environ['NO_PROXY'] = '127.0.0.1,localhost'
    os.environ['no_proxy'] = '127.0.0.1,localhost'
    if token:
        os.environ['GH_TOKEN'] = token
    try:
        yield
    finally:
        for k, v in saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


def subprocess_env(base_url, token=None):
    env = os.environ.copy()
    for k in ENV_KEYS:
        env.pop(k, None)
    env['GITHUB_API_BASE'] = base_url
    env['NO_PROXY'] = '127.0.0.1,localhost'
    env['no_proxy'] = '127.0.0.1,localhost'
    env['PYTHONIOENCODING'] = 'utf-8'
    if token:
        env['GH_TOKEN'] = token
    return env


def configure_ok(server):
    server.releases.clear()
    server.contents.clear()
    server.release_errors.clear()
    server.contents_errors.clear()
    server.bad_json_tags.clear()
    server.drop = False
    server.all_error = 0
    server.requests.clear()
    server.releases['v1.2.4'] = copy.deepcopy(BASE_RELEASE_RAW)
    server.contents['dist/latest.txt'] = 'v1.2.4\n'
    server.contents['dist/SHA256SUMS'] = BASE_SUMS_TEXT


def test_compare_logic():
    print('== tag 基线：新 tag 双 ref 精确剔除 / 旧 tag 变化 ==')
    verify_case('新增 tag 的 ref 与 ^{} 双行、旧 tag 原样 → 通过', True,
                tags=TAGS_WITH_NEW, sums=BASE_SUMS_TEXT)
    verify_case('本次新 tag 尚未出现、旧 tag 不变 → 通过', True,
                tags=BASE_TAGS, sums=BASE_SUMS_TEXT)
    t = copy.deepcopy(TAGS_WITH_NEW)
    t['refs/tags/v1.2.3'] = '9' * 40
    verify_case('原有 tag SHA 被改 → 失败', False, tags=t,
                contains=('指向变化', 'v1.2.3'))
    t = copy.deepcopy(TAGS_WITH_NEW)
    del t['refs/tags/v1.2.4']
    del t['refs/tags/v1.2.4^{}']
    verify_case('原有 annotated tag 的 ref 与 ^{} 被删 → 失败', False, tags=t,
                contains=('tag 缺失', 'v1.2.4'))
    t = copy.deepcopy(TAGS_WITH_NEW)
    t['refs/tags/v1.2.4^{}'] = '9' * 40
    verify_case('原有 tag 的 ^{} 解引用 SHA 被改 → 失败', False, tags=t,
                contains=('v1.2.4^{}',))
    t = copy.deepcopy(TAGS_WITH_NEW)
    t['refs/tags/v1.2.6'] = '9' * 40
    verify_case('多出未知新 tag → 失败', False, tags=t,
                contains=('tag 多出', 'v1.2.6'))

    print('== 上一版 Release 六字段全量比对 ==')
    verify_case('正文变化（body_sha256）→ 失败', False,
                release=release_with(body='## 更新内容\n\n- 已改变\n'),
                contains=('body_sha256',))
    verify_case('published_at 变化 → 失败', False,
                release=release_with(published_at='2026-12-27T08:28:41Z'),
                contains=('published_at',))
    verify_case('draft 变化 → 失败', False,
                release=release_with(draft=True), contains=('Release.draft',))
    verify_case('prerelease 变化 → 失败', False,
                release=release_with(prerelease=True), contains=('Release.prerelease',))
    verify_case('tag_name 变化 → 失败', False,
                release=release_with(tag_name='v1.2.4-other'), contains=('tag_name',))

    assets = copy.deepcopy(BASE_RELEASE_RAW['assets'])
    assets[0]['size'] += 1
    verify_case('附件 size 变化 → 失败', False, release=release_with(assets=assets),
                contains=(assets[0]['name'], 'size'))
    assets = copy.deepcopy(BASE_RELEASE_RAW['assets'])
    missing = assets.pop(0)['name']
    verify_case('附件减少一个 → 失败', False, release=release_with(assets=assets),
                contains=('附件缺失', missing))
    assets = copy.deepcopy(BASE_RELEASE_RAW['assets'])
    old_name = assets[0]['name']
    assets[0]['name'] = 'renamed-' + old_name
    verify_case('附件名变化 → 失败', False, release=release_with(assets=assets),
                contains=('附件缺失', old_name, 'renamed-' + old_name))
    assets = copy.deepcopy(BASE_RELEASE_RAW['assets'])
    assets.append(asset('extra.txt', 77, 7))
    verify_case('附件多出一个 → 失败', False, release=release_with(assets=assets),
                contains=('附件多出', 'extra.txt'))
    for i, a in enumerate(BASE_RELEASE_RAW['assets']):
        assets = copy.deepcopy(BASE_RELEASE_RAW['assets'])
        assets[i]['digest'] = 'sha256:' + h(900 + i)
        verify_case('附件 digest 变化 → 失败（%s）' % a['name'], False,
                    release=release_with(assets=assets),
                    contains=('digest', a['name']))

    print('== 当前 main latest.txt ==')
    verify_case('latest.txt 不等于 --new-tag → 失败', False,
                latest='v1.2.4\n', contains=('latest.txt', 'v1.2.5'))
    verify_case('latest.txt 带首尾空白/CRLF 按 strip 比较 → 通过', True,
                latest='  v1.2.5\r\n')

    print('== dist：基线版本保留包与更老版本轮换 ==')
    expect('轮换样本覆盖：更老版本移除且 kit 哈希改变',
           all(x not in CURRENT_SUMS for x in (
               'luci-app-mtun-xd_1.2.2_all.ipk', 'luci-app-mtun-xd-1.2.2.apk',
               'luci-app-mtun-xd_1.2.3_all.ipk', 'luci-app-mtun-xd-1.2.3.apk'))
           and CURRENT_SUMS['mihomo-deploy.tar.gz'] != BASE_SUMS['mihomo-deploy.tar.gz']
           and CURRENT_SUMS['mihomo-deploy.zip'] != BASE_SUMS['mihomo-deploy.zip'])
    verify_case('更老版本轮换移除 + 未版本化 kit 哈希变化 → 通过', True)
    for name in BASE_RETAINED:
        s = dict(CURRENT_SUMS)
        del s[name]
        verify_case('基线版本保留包消失 → 失败（%s）' % name, False,
                    sums=sums_text(s), contains=('消失', name))
    for i, name in enumerate(BASE_RETAINED):
        s = dict(CURRENT_SUMS)
        s[name] = h(500 + i)
        verify_case('基线版本保留包哈希变化 → 失败（%s）' % name, False,
                    sums=sums_text(s), contains=('哈希变化', name))
    verify_case('SHA256SUMS 格式损坏 → 失败', False,
                sums='not-a-valid-sha-line\n', contains=('SHA256SUMS',))


def test_http_errors(server):
    print('== GitHub API / 网络异常必须显式失败 ==')
    for code in (403, 404, 500):
        configure_ok(server)
        server.release_errors['v1.2.4'] = code
        ok = False
        err = ''
        with local_env(server.base_url):
            try:
                tool.fetch_release(REPO, 'v1.2.4')
            except tool.BaselineError as e:
                ok = True
                err = str(e)
        expect('Release API HTTP %d → 明确失败' % code,
               ok and ('HTTP %d' % code) in err, err)

    configure_ok(server)
    server.release_errors['v1.2.4'] = 404
    ok = False
    err = ''
    with local_env(server.base_url), \
            mock.patch.object(tool, 'remote_tags', return_value=BASE_TAGS):
        try:
            tool.verify_baseline(baseline_fixture(), REPO, 'origin', NEW_TAG)
        except tool.BaselineError as e:
            ok = True
            err = str(e)
    expect('verify 遇到 Release 404 → 不当作无变化，明确失败',
           ok and 'HTTP 404' in err, err)

    configure_ok(server)
    server.drop = True
    ok = False
    err = ''
    with local_env(server.base_url):
        try:
            tool.fetch_release(REPO, 'v1.2.4')
        except tool.BaselineError as e:
            ok = True
            err = str(e)
    expect('网络连接异常 → 明确失败', ok and '网络错误' in err, err)

    configure_ok(server)
    server.bad_json_tags.add('v1.2.4')
    ok = False
    err = ''
    with local_env(server.base_url):
        try:
            tool.fetch_release(REPO, 'v1.2.4')
        except tool.BaselineError as e:
            ok = True
            err = str(e)
    expect('Release API 返回非法 JSON → 明确失败',
           ok and 'JSON' in err, err)

    configure_ok(server)
    server.contents_errors['dist/latest.txt'] = 500
    ok = False
    err = ''
    with local_env(server.base_url):
        try:
            tool.fetch_contents(REPO, 'dist/latest.txt')
        except tool.BaselineError as e:
            ok = True
            err = str(e)
    expect('Contents API HTTP 500 → 明确失败', ok and 'HTTP 500' in err, err)

    configure_ok(server)
    server.release_errors['v1.2.4'] = 500
    ok = False
    err = ''
    with local_env(server.base_url), \
            mock.patch.object(tool, 'remote_tags', return_value=BASE_TAGS):
        try:
            tool.verify_baseline(baseline_fixture(), REPO, 'origin', NEW_TAG)
        except tool.BaselineError as e:
            ok = True
            err = str(e)
    expect('verify 遇到 API 500 → 非零失败（不当作无变化）',
           ok and 'HTTP 500' in err, err)

    print('== 请求头、API base 与原文接口 ==')
    configure_ok(server)
    with local_env(server.base_url, token='local-test-token'):
        tool.fetch_release(REPO, 'v1.2.4')
        tool.fetch_contents(REPO, 'dist/latest.txt')
    reqs = list(server.requests)
    rel = next((r for r in reqs if '/releases/tags/v1.2.4' in r['path']), None)
    content = next((r for r in reqs if '/contents/dist/latest.txt' in r['path']), None)
    expect('Release 请求：UA / Accept / Bearer',
           rel is not None
           and rel['path'] == '/repos/%s/releases/tags/v1.2.4' % REPO
           and rel['headers'].get('user-agent') == tool.USER_AGENT
           and rel['headers'].get('accept') == 'application/vnd.github+json'
           and rel['headers'].get('authorization') == 'Bearer local-test-token',
           repr(rel))
    expect('Contents 请求：raw / ref=main / Bearer',
           content is not None
           and content['path'] == '/repos/%s/contents/dist/latest.txt' % REPO
           and content['query'].get('ref') == ['main']
           and content['headers'].get('accept') == 'application/vnd.github.raw'
           and content['headers'].get('authorization') == 'Bearer local-test-token',
           repr(content))


def git_run(git, cwd, args):
    r = subprocess.run([git, '-C', str(cwd)] + args, capture_output=True, text=True,
                       encoding='utf-8', errors='replace')
    if r.returncode != 0:
        raise RuntimeError('git %s 失败：%s' % (' '.join(args), (r.stderr or r.stdout)[-300:]))


def run_cli(args, env, cwd=ROOT):
    return subprocess.run([sys.executable, str(TOOL)] + args, cwd=str(cwd), env=env,
                          capture_output=True, text=True, encoding='utf-8',
                          errors='replace', timeout=60)


def test_cli_e2e(server):
    print('== CLI 端到端：snapshot / verify（本地 HTTP + 临时 git 仓库） ==')
    sv = subprocess_env(server.base_url)
    r = run_cli(['--help'], sv)
    expect('CLI --help 正常退出并列出 snapshot/verify',
           r.returncode == 0 and 'snapshot' in r.stdout and 'verify' in r.stdout,
           (r.stdout + r.stderr)[:300])

    git = shutil.which('git')
    if not git:
        expect('git 可用（CLI 端到端前提）', False, 'PATH 中没有 git')
        return
    expect('git 可用（CLI 端到端前提）', True)

    with tempfile.TemporaryDirectory(prefix='mtun-release-baseline-') as td:
        remote = Path(td) / 'remote-repo'
        remote.mkdir()
        git_run(git, remote, ['init', '-q'])
        git_run(git, remote, ['config', 'user.name', 'MTUN Baseline Test'])
        git_run(git, remote, ['config', 'user.email', 'baseline@example.invalid'])
        for version in ('v1.2.2', 'v1.2.3', 'v1.2.4'):
            git_run(git, remote, [
                'commit', '-q', '--no-verify', '--allow-empty',
                '-m', 'test: baseline %s' % version])
            if version == 'v1.2.2':
                git_run(git, remote, ['tag', version])
            else:
                git_run(git, remote, ['tag', '-a', version, '-m', 'test: release %s' % version])

        configure_ok(server)
        server.requests.clear()
        out = Path(td) / 'nested' / 'release-baseline.json'
        env_token = subprocess_env(server.base_url, token='local-test-token')
        r = run_cli(['--repo', 'fixture/repo', '--remote', remote.as_posix(),
                     'snapshot', '--prev-tag', 'v1.2.4', '--out', str(out)], env_token)
        expect('CLI snapshot 成功退出 0 并自动创建父目录/基线文件',
               r.returncode == 0 and out.is_file() and '基线已写入' in r.stdout,
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-300:], r.stderr[-300:]))
        if not out.is_file():
            return
        raw = out.read_text(encoding='utf-8')
        data = json.loads(raw)
        expect('snapshot JSON 为 UTF-8 ensure_ascii=False（中文资产名不转义）',
               '说明-中文.txt' in raw and '\\u8bf4' not in raw)
        old_tags = tool.remote_tags(remote.as_posix())
        expect('snapshot tags 含 annotated tag 的 ref 与 ^{} 两条',
               data.get('tags') == old_tags
               and 'refs/tags/v1.2.4' in data.get('tags', {})
               and 'refs/tags/v1.2.4^{}' in data.get('tags', {})
               and 'refs/tags/v1.2.5' not in data.get('tags', {}),
               repr(data.get('tags')))
        expect('snapshot 记录六字段规范化 Release、latest.txt 与 SHA256SUMS',
               data.get('prev_tag') == 'v1.2.4'
               and data.get('prev_release') == BASE_RELEASE
               and data.get('baseline_latest_txt') == 'v1.2.4'
               and data.get('sha256sums') == BASE_SUMS,
               repr({k: data.get(k) for k in (
                   'prev_tag', 'prev_release', 'baseline_latest_txt', 'sha256sums')})[:500])
        reqs = list(server.requests)
        rel_req = next((x for x in reqs if '/releases/tags/v1.2.4' in x['path']), None)
        contents = [x for x in reqs if '/contents/' in x['path']]
        expect('snapshot 用 Release API + Contents API raw/ref=main 拉取',
               rel_req is not None
               and {x['path'] for x in contents} == {
                   '/repos/fixture/repo/contents/dist/latest.txt',
                   '/repos/fixture/repo/contents/dist/SHA256SUMS'}
               and all(x['query'].get('ref') == ['main'] for x in contents)
               and all(x['headers'].get('accept') == 'application/vnd.github.raw'
                       for x in contents),
               repr(reqs)[:600])
        expect('snapshot 请求带 Bearer token',
               rel_req is not None
               and rel_req['headers'].get('authorization') == 'Bearer local-test-token'
               and all(x['headers'].get('authorization') == 'Bearer local-test-token'
                       for x in contents))

        # 模拟发布完成：新增 annotated tag v1.2.5（ref + ^{}），main dist 更新。
        git_run(git, remote, [
            'commit', '-q', '--no-verify', '--allow-empty',
            '-m', 'test: release v1.2.5'])
        git_run(git, remote, ['tag', '-a', 'v1.2.5', '-m', 'test: release v1.2.5'])
        cur_tags = tool.remote_tags(remote.as_posix())
        expect('端到端样本：新 tag ref 与 ^{} 同时存在，旧 tag 原样',
               'refs/tags/v1.2.5' in cur_tags
               and 'refs/tags/v1.2.5^{}' in cur_tags
               and all(cur_tags.get(k) == v for k, v in old_tags.items()))
        server.contents['dist/latest.txt'] = 'v1.2.5\n'
        server.contents['dist/SHA256SUMS'] = CURRENT_SUMS_TEXT
        baseline_sha = hashlib.sha256(out.read_bytes()).hexdigest()
        r = run_cli(['--repo', 'fixture/repo', '--remote', remote.as_posix(),
                     'verify', '--baseline', str(out), '--new-tag', 'v1.2.5'], env_token)
        expect('CLI verify 成功退出 0 并输出统一通过文案',
               r.returncode == 0
               and r.stdout.strip().splitlines()[-1:] == [tool.SUCCESS_MSG],
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-400:], r.stderr[-400:]))
        expect('CLI verify 未改写基线 JSON（只读）',
               hashlib.sha256(out.read_bytes()).hexdigest() == baseline_sha)

        server.contents['dist/latest.txt'] = 'v1.2.4\n'
        r = run_cli(['--repo', 'fixture/repo', '--remote', remote.as_posix(),
                     'verify', '--baseline', str(out), '--new-tag', 'v1.2.5'], env_token)
        expect('CLI verify latest.txt 不符 → exit 1 且打印明确差异',
               r.returncode == 1 and '✘' in r.stderr and 'latest.txt' in r.stderr
               and tool.SUCCESS_MSG not in r.stdout,
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-300:], r.stderr[-500:]))

        server.contents['dist/latest.txt'] = 'v1.2.5\n'
        server.release_errors['v1.2.4'] = 500
        r = run_cli(['--repo', 'fixture/repo', '--remote', remote.as_posix(),
                     'verify', '--baseline', str(out), '--new-tag', 'v1.2.5'], env_token)
        expect('CLI verify API 500 → exit 1 且不被当作无变化',
               r.returncode == 1 and 'HTTP 500' in r.stderr,
               'rc=%s err=%r' % (r.returncode, r.stderr[-500:]))

        server.release_errors.clear()
        server.drop = True
        r = run_cli(['--repo', 'fixture/repo', '--remote', remote.as_posix(),
                     'verify', '--baseline', str(out), '--new-tag', 'v1.2.5'], env_token)
        expect('CLI verify 网络异常 → exit 1',
               r.returncode == 1 and '网络错误' in r.stderr,
               'rc=%s err=%r' % (r.returncode, r.stderr[-500:]))
        server.drop = False

        r = run_cli(['--repo', 'fixture/repo', '--remote', remote.as_posix(),
                     'verify', '--baseline', str(Path(td) / 'missing.json'),
                     '--new-tag', 'v1.2.5'], env_token)
        expect('CLI verify 基线文件缺失 → exit 1 且明确报错',
               r.returncode == 1 and '无法读取基线 JSON' in r.stderr,
               'rc=%s err=%r' % (r.returncode, r.stderr[-400:]))


def main():
    git = shutil.which('git')
    if not git:
        print('✘ 需要 git 才能运行基线回归')
        return 1
    server = MockGitHub().start()
    try:
        test_compare_logic()
        test_http_errors(server)
        test_cli_e2e(server)
    finally:
        server.stop()
    failed = [label for label, ok in results if not ok]
    if failed:
        print('\n✘ 发布基线回归失败 %d/%d 项：' % (len(failed), len(results)))
        for label in failed:
            print('  · ' + label)
        return 1
    print('\n✔ 发布基线与历史对账回归通过（%d 项）' % len(results))
    return 0


if __name__ == '__main__':
    try:
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
        sys.stderr.reconfigure(encoding='utf-8', errors='replace')
    except Exception:
        pass
    sys.exit(main())
