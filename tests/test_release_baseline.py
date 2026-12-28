#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""tools/check-release-baseline.py 的离线回归。

不访问真实 GitHub：Release / Contents / git refs / git tags / 附件下载均由本机
ThreadingHTTPServer 提供，远端 tag 由临时 git 仓库经真实 `git ls-remote --tags`
读取。比较逻辑用函数级 mock 覆盖，另用真实 Python 子进程跑 snapshot / verify /
verify-current 端到端；所有临时目录在测试结束后必须清理。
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
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / 'tools' / 'check-release-baseline.py'
REPO = 'OpenWrt-MTUN-XD/OpenWrt-MTUN-XD'
NEW_TAG = 'v1.2.5'
CUR_TAG = 'v1.2.5'
CUR_COMMIT = 'c' * 40
CUR_ANNOTATED_SHA = 'a' * 40
APK_NAME = 'luci-app-mtun-xd-1.2.5.apk'
IPK_NAME = 'luci-app-mtun-xd_1.2.5_all.ipk'
APK_BYTES = b'MTUN-XD offline fixture apk payload 1.2.5\n'
IPK_BYTES = b'MTUN-XD offline fixture ipk payload 1.2.5\n'
APK_SHA = hashlib.sha256(APK_BYTES).hexdigest()
IPK_SHA = hashlib.sha256(IPK_BYTES).hexdigest()
CREATED_TEMP_DIRS = []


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

CAPTURE_TOOL = ROOT / 'tools' / 'capture-pre-upload-state.py'
CAP_GENKIT_REPO = 'OpenWrt-MTUN-XD/genkit'
CAP_MAIN_SHA = 'e' * 40
CAP_OTHER_MAIN_SHA = 'd' * 40
CAP_SOURCE_SHA = 'b' * 40
CAP_TAG = 'v1.2.5'
CAP_RUN_ID = '987654321'
CAP_RUN_ATTEMPT = '2'
CAP_ANNOTATED_SHA = '9' * 40
CAP_TAG_COMMIT = '7' * 40
CAP_TARGET_BODY = '## 更新内容\n\n- 目标版本正文\n'
CAP_GENKIT_RAW = {
    'tag_name': 'genkit',
    'assets': [
        {'name': 'generator.sh', 'digest': 'SHA256:' + h(201).upper(), 'size': 37358},
        {'name': 'mihomo-deploy.tar.gz', 'digest': 'sha256:' + h(202), 'size': 337403},
        {'name': 'mihomo-deploy.zip', 'digest': 'sha256:' + h(203), 'size': 348803},
    ],
}
CAP_TARGET_RELEASE_RAW = {
    'tag_name': CAP_TAG,
    'name': 'MTUN-XD v1.2.5',
    'published_at': '2026-12-29T00:00:00Z',
    'draft': False,
    'prerelease': False,
    'body': CAP_TARGET_BODY,
    'assets': [
        {'name': APK_NAME, 'digest': 'sha256:' + h(301), 'size': 109034,
         'state': 'uploaded'},
        {'name': IPK_NAME, 'digest': 'sha256:' + h(302), 'size': 110077,
         'state': 'uploaded'},
    ],
}
CAP_MAIN_LATEST = b'v1.2.5\n'
CAP_MAIN_SUMS = b'main-dist-sums-fixture\n'
CAP_CF_LATEST = b'v1.2.5\n'
CAP_CF_SUMS = b'cf-sums-fixture\n'


def baseline_fixture():
    return {
        'repo': REPO,
        'remote': 'origin',
        'prev_tag': 'v1.2.4',
        'tags': copy.deepcopy(BASE_TAGS),
        'prev_release': copy.deepcopy(BASE_RELEASE),
        'baseline_latest_txt': 'v1.2.4',
        'sha256sums': copy.deepcopy(BASE_SUMS),
        # 基线必须绑定生成它的脚本当前字节哈希；不写死，随工具改动自动跟随。
        'tool_sha256': tool.tool_sha256(),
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
    """本地 GitHub API mock：Release / Contents / git refs / git tags / 附件下载。

    所有请求都留在 127.0.0.1；未知路径仍返回 404。
    """

    def __init__(self):
        self.releases = {}
        self.contents = {}
        self.contents_by_ref = {}
        self.enforce_contents_ref = False
        self.main_sha = None
        self.main_commit_error = 0
        self.cf_latest = b'v1.2.5\n'
        self.cf_sums = b''
        self.tag_refs = {}
        self.tag_objects = {}
        self.downloads = {}
        self.release_errors = {}
        self.contents_errors = {}
        self.tag_ref_errors = {}
        self.tag_object_errors = {}
        self.download_errors = {}
        self.bad_json_tags = set()
        self.bad_json_paths = set()
        self.drop_paths = set()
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
                if state.drop or path in state.drop_paths:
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
                if path in state.bad_json_paths:
                    self._send(200, b'{not-json')
                    return

                if path in ('/latest.txt', '/SHA256SUMS'):
                    data = state.cf_latest if path == '/latest.txt' else state.cf_sums
                    self._send(200, data, 'text/plain; charset=utf-8')
                    return

                m = re.match(r'^/repos/([^/]+/[^/]+)/commits/main$', path)
                if m:
                    status = state.main_commit_error or state.all_error
                    if status:
                        self._send(status, json.dumps({'message': 'injected error'}))
                    elif not state.main_sha:
                        self._send(404, json.dumps({'message': 'Not Found'}))
                    else:
                        self._send(200, json.dumps({'sha': state.main_sha}))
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
                    ref = (query.get('ref') or [None])[0]
                    status = state.contents_errors.get(rel) or state.all_error
                    if status:
                        self._send(status, json.dumps({'message': 'injected error'}))
                    elif ref is not None and state.enforce_contents_ref and ref != state.main_sha:
                        self._send(404, json.dumps({'message': 'Not Found (ref mismatch)'}))
                    elif ref is not None and (rel, ref) in state.contents_by_ref:
                        self._send(200, state.contents_by_ref[(rel, ref)], 'application/octet-stream')
                    elif rel not in state.contents:
                        self._send(404, json.dumps({'message': 'Not Found'}))
                    else:
                        self._send(200, state.contents[rel], 'application/octet-stream')
                    return

                m = re.match(r'^/repos/([^/]+/[^/]+)/git/ref/tags/(.+)$', path)
                if m:
                    tag = m.group(2)
                    status = state.tag_ref_errors.get(tag) or state.all_error
                    if status:
                        self._send(status, json.dumps({'message': 'injected error'}))
                    elif tag not in state.tag_refs:
                        self._send(404, json.dumps({'message': 'Not Found'}))
                    else:
                        self._send(200, json.dumps(state.tag_refs[tag], ensure_ascii=False))
                    return

                m = re.match(r'^/repos/([^/]+/[^/]+)/git/tags/(.+)$', path)
                if m:
                    sha = m.group(2)
                    status = state.tag_object_errors.get(sha) or state.all_error
                    if status:
                        self._send(status, json.dumps({'message': 'injected error'}))
                    elif sha not in state.tag_objects:
                        self._send(404, json.dumps({'message': 'Not Found'}))
                    else:
                        self._send(200, json.dumps(state.tag_objects[sha], ensure_ascii=False))
                    return

                m = re.match(r'^/download/(.+)$', path)
                if m:
                    name = m.group(1)
                    status = state.download_errors.get(name) or state.all_error
                    if status:
                        self._send(status, json.dumps({'message': 'injected error'}))
                    elif name not in state.downloads:
                        self._send(404, json.dumps({'message': 'Not Found'}))
                    else:
                        self._send(200, state.downloads[name], 'application/octet-stream')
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
    'GITHUB_API_BASE', 'CF_BASE_URL', 'GH_TOKEN', 'GITHUB_TOKEN', 'NO_PROXY', 'no_proxy',
    'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy',
)


@contextlib.contextmanager
def local_env(base_url, token=None):
    saved = {k: os.environ.get(k) for k in ENV_KEYS}
    for k in ENV_KEYS:
        os.environ.pop(k, None)
    os.environ['GITHUB_API_BASE'] = base_url
    os.environ['CF_BASE_URL'] = base_url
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
    env['CF_BASE_URL'] = base_url
    env['NO_PROXY'] = '127.0.0.1,localhost'
    env['no_proxy'] = '127.0.0.1,localhost'
    env['PYTHONIOENCODING'] = 'utf-8'
    if token:
        env['GH_TOKEN'] = token
    return env


def configure_ok(server):
    server.releases.clear()
    server.contents.clear()
    server.contents_by_ref.clear()
    server.enforce_contents_ref = False
    server.main_sha = None
    server.main_commit_error = 0
    server.cf_latest = b'v1.2.5\n'
    server.cf_sums = b''
    server.tag_refs.clear()
    server.tag_objects.clear()
    server.downloads.clear()
    server.release_errors.clear()
    server.contents_errors.clear()
    server.tag_ref_errors.clear()
    server.tag_object_errors.clear()
    server.download_errors.clear()
    server.bad_json_tags.clear()
    server.bad_json_paths.clear()
    server.drop_paths.clear()
    server.drop = False
    server.all_error = 0
    server.requests.clear()
    server.releases['v1.2.4'] = copy.deepcopy(BASE_RELEASE_RAW)
    server.contents['dist/latest.txt'] = 'v1.2.4\n'
    server.contents['dist/SHA256SUMS'] = BASE_SUMS_TEXT


@contextlib.contextmanager
def temp_dir(prefix='mtun-release-baseline-'):
    """登记用过的临时目录，便于测试结束后断言无残留。"""
    with tempfile.TemporaryDirectory(prefix=prefix) as td:
        CREATED_TEMP_DIRS.append(td)
        yield Path(td)


def write_packages(directory, *, apk_bytes=APK_BYTES, ipk_bytes=IPK_BYTES,
                   include_apk=True, include_ipk=True):
    d = Path(directory)
    d.mkdir(parents=True, exist_ok=True)
    if include_apk:
        (d / APK_NAME).write_bytes(apk_bytes)
    if include_ipk:
        (d / IPK_NAME).write_bytes(ipk_bytes)
    return d


def mixed_case_hex(digest):
    return ''.join(ch.upper() if i % 2 else ch for i, ch in enumerate(digest))


def find_asset(assets, name):
    for a in assets:
        if a['name'] == name:
            return a
    raise AssertionError('fixture 中没有附件：%s' % name)


def current_assets(base_url, apk_digest='SHA256:' + APK_SHA.upper(),
                   ipk_digest='sHa256:' + mixed_case_hex(IPK_SHA),
                   include_apk=True, include_ipk=True):
    """verify-current 的 Release 附件；browser_download_url 动态指向本地 mock。"""
    assets = []
    if include_apk:
        assets.append({
            'name': APK_NAME,
            'digest': apk_digest,
            'size': len(APK_BYTES),
            'browser_download_url': '%s/download/%s'
                                    % (base_url, urllib.parse.quote(APK_NAME)),
        })
    if include_ipk:
        assets.append({
            'name': IPK_NAME,
            'digest': ipk_digest,
            'size': len(IPK_BYTES),
            'browser_download_url': '%s/download/%s'
                                    % (base_url, urllib.parse.quote(IPK_NAME)),
        })
    assets.append({
        'name': '说明-中文.txt',
        'digest': 'sha256:' + h(77),
        'size': 8,
        'browser_download_url': '%s/download/%s'
                                % (base_url, urllib.parse.quote('说明-中文.txt')),
    })
    return assets


def current_release(server, **changes):
    raw = {
        'tag_name': CUR_TAG,
        'published_at': '2026-12-28T00:00:00Z',
        'draft': False,
        'prerelease': False,
        'body': '## 更新内容\n\n- 当前发布样本\n',
        'assets': current_assets(server.base_url),
    }
    raw.update(changes)
    return raw


def configure_current(server, *, ref_type='tag', target_type='commit', target_sha=CUR_COMMIT,
                      release_changes=None, assets=None, include_release=True,
                      downloads=None):
    """配置 verify-current 的成功样本，再让单个用例按需改坏一处。"""
    configure_ok(server)
    if ref_type == 'tag':
        server.tag_refs[CUR_TAG] = {
            'ref': 'refs/tags/' + CUR_TAG,
            'object': {'type': 'tag', 'sha': CUR_ANNOTATED_SHA},
        }
        server.tag_objects[CUR_ANNOTATED_SHA] = {
            'sha': CUR_ANNOTATED_SHA,
            'object': {'type': target_type, 'sha': target_sha},
        }
    else:
        server.tag_refs[CUR_TAG] = {
            'ref': 'refs/tags/' + CUR_TAG,
            'object': {'type': ref_type, 'sha': target_sha},
        }
    raw = current_release(server, **(release_changes or {}))
    if assets is not None:
        raw['assets'] = assets
    if include_release:
        server.releases[CUR_TAG] = raw
    server.downloads[APK_NAME] = APK_BYTES
    server.downloads[IPK_NAME] = IPK_BYTES
    if downloads:
        server.downloads.update(downloads)
    return raw


def configure_tag_chain(server, depth):
    """构造 depth 层 annotated tag 链，最后一层指向 commit。"""
    configure_ok(server)
    shas = ['%040x' % (0xd000 + i) for i in range(depth)]
    for i, sha in enumerate(shas):
        if i + 1 < len(shas):
            child = {'type': 'tag', 'sha': shas[i + 1]}
        else:
            child = {'type': 'commit', 'sha': CUR_COMMIT}
        server.tag_objects[sha] = {'sha': sha, 'object': child}
    server.tag_refs[CUR_TAG] = {
        'ref': 'refs/tags/' + CUR_TAG,
        'object': {'type': 'tag', 'sha': shas[0]},
    }
    server.releases[CUR_TAG] = current_release(server)
    return shas


def configure_capture(server, *, main_sha=CAP_MAIN_SHA, tag_kind='none',
                      with_target_release=False):
    """配置 capture-pre-upload-state.py 的离线成功样本；单个用例再按需改坏一处。"""
    configure_ok(server)
    server.main_sha = main_sha
    server.enforce_contents_ref = True
    server.cf_latest = CAP_CF_LATEST
    server.cf_sums = CAP_CF_SUMS
    server.contents_by_ref[('dist/latest.txt', main_sha)] = CAP_MAIN_LATEST
    server.contents_by_ref[('dist/SHA256SUMS', main_sha)] = CAP_MAIN_SUMS
    server.contents_by_ref[('dist/latest.txt', CAP_OTHER_MAIN_SHA)] = b'v0.0.0\n'
    server.contents_by_ref[('dist/SHA256SUMS', CAP_OTHER_MAIN_SHA)] = b'other-dist-sums\n'
    server.releases['genkit'] = copy.deepcopy(CAP_GENKIT_RAW)
    if with_target_release:
        server.releases[CAP_TAG] = copy.deepcopy(CAP_TARGET_RELEASE_RAW)
    if tag_kind == 'annotated':
        server.tag_refs[CAP_TAG] = {
            'ref': 'refs/tags/' + CAP_TAG,
            'object': {'type': 'tag', 'sha': CAP_ANNOTATED_SHA},
        }
        server.tag_objects[CAP_ANNOTATED_SHA] = {
            'sha': CAP_ANNOTATED_SHA,
            'object': {'type': 'commit', 'sha': CAP_TAG_COMMIT},
        }
    elif tag_kind == 'blob':
        server.tag_refs[CAP_TAG] = {
            'ref': 'refs/tags/' + CAP_TAG,
            'object': {'type': 'blob', 'sha': '6' * 40},
        }


def capture_cli(out, *, tag=CAP_TAG, expected=None, require_complete=False,
                run_meta=False):
    args = ['--repo', REPO, '--genkit-repo', CAP_GENKIT_REPO,
            '--tag', tag, '--out', str(out)]
    if expected is not None:
        args += ['--expected-main-sha', expected]
    if require_complete:
        args.append('--require-complete')
    if run_meta:
        args += ['--run-id', CAP_RUN_ID, '--run-attempt', CAP_RUN_ATTEMPT,
                 '--source-sha', CAP_SOURCE_SHA]
    return args


def run_capture(server, args, token='test-token'):
    env = subprocess_env(server.base_url, token=token)
    return subprocess.run([sys.executable, str(CAPTURE_TOOL)] + args,
                          cwd=str(ROOT), env=env, capture_output=True, text=True,
                          encoding='utf-8', errors='replace', timeout=60)


def load_capture_json(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def run_verify_current(server, packages_dir=None, expected_tag_sha=None,
                       allow_prerelease=False, tag=CUR_TAG, token=None):
    """走真实本地 HTTP 调用 verify_current，捕获 stdout 与 BaselineError。"""
    buf = io.StringIO()
    with local_env(server.base_url, token=token):
        try:
            with contextlib.redirect_stdout(buf):
                rc = tool.verify_current(REPO, tag, expected_tag_sha=expected_tag_sha,
                                         packages_dir=packages_dir,
                                         allow_prerelease=allow_prerelease)
            return True, rc, buf.getvalue(), ''
        except tool.BaselineError as e:
            return False, None, buf.getvalue(), str(e)


def current_case(label, want_ok, server, contains=(), **kwargs):
    ok, rc, out, err = run_verify_current(server, **kwargs)
    if want_ok:
        passed = (ok and rc == 0 and out.splitlines() == [tool.SUCCESS_CURRENT_MSG] and not err)
    else:
        passed = ((not ok) and bool(err) and all(s in err for s in contains)
                  and tool.SUCCESS_CURRENT_MSG not in out)
    expect(label, passed, 'ok=%r rc=%r err=%r out=%r' % (ok, rc, err[:500], out[:200]))


def verify_identity_case(label, baseline, contains=()):
    """在 mock 掉所有 git/HTTP 读取的前提下，确认身份检查先于它们执行。"""
    calls = []

    def boom(*args, **kwargs):
        calls.append(1)
        raise AssertionError('identity check must happen before git/HTTP')

    buf = io.StringIO()
    with mock.patch.object(tool, 'remote_tags', side_effect=boom), \
            mock.patch.object(tool, 'fetch_release', side_effect=boom), \
            mock.patch.object(tool, 'fetch_contents', side_effect=boom):
        try:
            with contextlib.redirect_stdout(buf):
                tool.verify_baseline(baseline, REPO, 'origin', NEW_TAG)
            err = ''
        except tool.BaselineError as e:
            err = str(e)
        except AssertionError as e:
            err = 'identity check did not happen first: %s' % e
    passed = (not calls and bool(err) and 'identity check did not happen first' not in err
              and all(s in err for s in contains)
              and tool.SUCCESS_MSG not in buf.getvalue())
    expect(label, passed, 'calls=%r err=%r out=%r' % (calls, err[:500], buf.getvalue()[:200]))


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


def test_tool_identity():
    print('== 基线与脚本身份绑定（tool_sha256） ==')
    b = baseline_fixture()
    b['tool_sha256'] = '0' * 64
    verify_identity_case('基线 tool_sha256 不匹配 → 读取 tag/Release/dist 前即失败', b,
                         contains=('tool_sha256', tool.tool_sha256(), '重新 snapshot'))
    b = baseline_fixture()
    del b['tool_sha256']
    verify_identity_case('基线缺少 tool_sha256 → 读取 tag/Release/dist 前即失败', b,
                         contains=('缺少 tool_sha256', '重新 snapshot'))
    b = baseline_fixture()
    b['tool_sha256'] = None
    verify_identity_case('基线 tool_sha256 为 null → 无法确认身份而失败', b,
                         contains=('缺少 tool_sha256',))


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

    with temp_dir() as td:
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
        expect('snapshot 基线记录当前脚本 tool_sha256（与工具文件实际 SHA-256 一致）',
               data.get('tool_sha256') == tool.tool_sha256()
               and data.get('tool_sha256') == hashlib.sha256(TOOL.read_bytes()).hexdigest()
               and re.fullmatch(r'[0-9a-f]{64}', data.get('tool_sha256', '')) is not None,
               repr(data.get('tool_sha256')))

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

        tampered = json.loads(out.read_text(encoding='utf-8'))
        tampered['tool_sha256'] = '0' * 64
        tampered_path = Path(td) / 'tampered-baseline.json'
        tampered_path.write_text(json.dumps(tampered, ensure_ascii=False), encoding='utf-8')
        server.requests.clear()
        r = run_cli(['--repo', 'fixture/repo', '--remote', remote.as_posix(),
                     'verify', '--baseline', str(tampered_path), '--new-tag', 'v1.2.5'], env_token)
        expect('CLI verify 基线 tool_sha256 不匹配 → exit 1，且零 HTTP 请求',
               r.returncode == 1 and '✘' in r.stderr and 'tool_sha256' in r.stderr
               and '重新 snapshot' in r.stderr and not server.requests
               and tool.SUCCESS_MSG not in r.stdout,
               'rc=%s out=%r err=%r reqs=%r' % (r.returncode, r.stdout[-200:], r.stderr[-400:],
                                                [x['path'] for x in server.requests]))
        del tampered['tool_sha256']
        missing_path = Path(td) / 'missing-tool-sha-baseline.json'
        missing_path.write_text(json.dumps(tampered, ensure_ascii=False), encoding='utf-8')
        server.requests.clear()
        r = run_cli(['--repo', 'fixture/repo', '--remote', remote.as_posix(),
                     'verify', '--baseline', str(missing_path), '--new-tag', 'v1.2.5'], env_token)
        expect('CLI verify 基线缺 tool_sha256 → exit 1，且零 HTTP 请求',
               r.returncode == 1 and '✘' in r.stderr and '缺少 tool_sha256' in r.stderr
               and '重新 snapshot' in r.stderr and not server.requests
               and tool.SUCCESS_MSG not in r.stdout,
               'rc=%s out=%r err=%r reqs=%r' % (r.returncode, r.stdout[-200:], r.stderr[-400:],
                                                [x['path'] for x in server.requests]))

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


def test_verify_current(server):
    print('== verify-current：tag 解引用 / 期望 SHA / API 异常 ==')
    with temp_dir() as td:
        pkgs = write_packages(td / 'packages')

        configure_current(server)
        current_case('annotated tag → commit、expected SHA（大写）与两核心包混合大小写 digest → 通过',
                     True, server, packages_dir=str(pkgs),
                     expected_tag_sha=CUR_COMMIT.upper(), token='local-test-token')
        reqs = list(server.requests)
        ref_req = next((r for r in reqs
                        if r['path'] == '/repos/%s/git/ref/tags/%s' % (REPO, CUR_TAG)), None)
        obj_req = next((r for r in reqs
                        if r['path'] == '/repos/%s/git/tags/%s' % (REPO, CUR_ANNOTATED_SHA)), None)
        rel_reqs = [r for r in reqs
                    if r['path'] == '/repos/%s/releases/tags/%s' % (REPO, CUR_TAG)]
        downloads = [r for r in reqs if r['path'].startswith('/download/')]
        expect('verify-current 走 git ref → git tag 对象 → Release，Release 只取一次且 digest 匹配时零下载',
               ref_req is not None and obj_req is not None and len(rel_reqs) == 1 and not downloads,
               repr([r['path'] for r in reqs]))
        expect('git ref / git tag / Release 请求带 UA、GitHub JSON Accept 与 Bearer token',
               all(x is not None
                   and x['headers'].get('user-agent') == tool.USER_AGENT
                   and x['headers'].get('accept') == 'application/vnd.github+json'
                   and x['headers'].get('authorization') == 'Bearer local-test-token'
                   for x in (ref_req, obj_req, rel_reqs[0] if rel_reqs else None)),
               repr([(r['path'], r['headers']) for r in reqs])[:800])

        configure_current(server, ref_type='commit')
        current_case('轻量 tag 直接指向 commit → 通过', True, server, packages_dir=str(pkgs))
        expect('轻量 tag 不请求 git/tags 对象',
               not any('/git/tags/' in r['path'] for r in server.requests),
               repr([r['path'] for r in server.requests]))

        configure_current(server)
        wrong = 'f' * 40
        current_case('expected tag SHA 不符 → 失败并打印实际与期望 SHA', False, server,
                     expected_tag_sha=wrong,
                     contains=('commit SHA 与期望不一致', CUR_COMMIT, wrong))

        configure_current(server)
        server.tag_refs.clear()
        current_case('tag 不存在（git ref 404）→ 明确失败', False, server,
                     contains=('tag ' + CUR_TAG + ' 不存在', 'HTTP 404'))

        configure_current(server)
        server.tag_ref_errors[CUR_TAG] = 500
        current_case('tag ref API 500 → 非零失败', False, server, contains=('HTTP 500',))

        configure_current(server)
        server.tag_object_errors[CUR_ANNOTATED_SHA] = 500
        current_case('tag 对象 API 500 → 非零失败', False, server, contains=('HTTP 500',))

        configure_current(server, target_type='blob', target_sha='d' * 40)
        current_case('annotated tag 解引用到 blob（非 commit）→ 失败', False, server,
                     contains=('不是 commit', 'blob'))

        configure_tag_chain(server, 10)
        current_case('10 层 annotated tag 链 → 解引用到 commit 通过', True, server)
        configure_tag_chain(server, 11)
        current_case('11 层 annotated tag 链 → 超过 10 层失败', False, server,
                     contains=('超过 10 层',))

        configure_current(server)
        server.bad_json_paths.add('/repos/%s/git/ref/tags/%s' % (REPO, CUR_TAG))
        current_case('tag ref 返回非法 JSON → 明确失败', False, server, contains=('JSON',))

        configure_current(server)
        server.bad_json_paths.add('/repos/%s/releases/tags/%s' % (REPO, CUR_TAG))
        current_case('Release 返回非法 JSON → 明确失败', False, server, contains=('JSON',))

        configure_current(server)
        server.drop = True
        current_case('连接断开/网络异常 → 明确失败', False, server, contains=('网络错误',))

        print('== verify-current：Release 元数据 ==')
        configure_current(server, release_changes={'draft': True})
        current_case('Release draft=true → 失败', False, server, packages_dir=str(pkgs),
                     contains=('draft', '未发布'))

        configure_current(server, release_changes={'prerelease': True})
        current_case('Release prerelease=true 默认拒绝 → 失败', False, server,
                     packages_dir=str(pkgs), contains=('prerelease', '--allow-prerelease'))
        current_case('Release prerelease=true 且显式 --allow-prerelease → 通过', True, server,
                     packages_dir=str(pkgs), allow_prerelease=True)

        configure_current(server, release_changes={'draft': True, 'prerelease': True})
        current_case('draft=true 即使 --allow-prerelease 也失败', False, server,
                     packages_dir=str(pkgs), allow_prerelease=True, contains=('draft',))

        configure_current(server, include_release=False)
        current_case('Release 不存在（404）→ 明确失败', False, server,
                     contains=('Release ' + CUR_TAG + ' 不存在', 'HTTP 404'))

        configure_current(server)
        server.release_errors[CUR_TAG] = 500
        current_case('Release API 500 → 非零失败', False, server, contains=('HTTP 500',))

        configure_current(server, release_changes={'tag_name': 'v1.2.4'})
        current_case('Release tag_name 与请求 tag 不符 → 失败', False, server,
                     contains=('tag_name', 'v1.2.4', CUR_TAG))

        print('== verify-current：核心包附件 / digest / 下载回退 ==')
        configure_current(server, assets=current_assets(server.base_url, include_apk=False))
        current_case('缺核心包附件 apk → 失败并点名', False, server, packages_dir=str(pkgs),
                     contains=('缺少核心包附件', APK_NAME))

        configure_current(server, assets=current_assets(server.base_url, include_ipk=False))
        current_case('缺核心包附件 ipk → 失败并点名', False, server, packages_dir=str(pkgs),
                     contains=('缺少核心包附件', IPK_NAME))

        assets = current_assets(server.base_url)
        assets.append(copy.deepcopy(find_asset(assets, APK_NAME)))
        configure_current(server, assets=assets)
        current_case('同名核心包附件重复（apk 两份）→ 失败', False, server,
                     packages_dir=str(pkgs), contains=('重名附件', APK_NAME))

        assets = current_assets(server.base_url)
        assets.append(copy.deepcopy(find_asset(assets, IPK_NAME)))
        configure_current(server, assets=assets)
        current_case('同名核心包附件重复（ipk 两份）→ 失败', False, server,
                     packages_dir=str(pkgs), contains=('重名附件', IPK_NAME))

        configure_current(server,
                          assets=current_assets(server.base_url, apk_digest='sha256:' + h(1)))
        current_case('apk digest 与本地实算不符 → 失败', False, server,
                     packages_dir=str(pkgs), contains=('digest 不一致', APK_NAME, '本地实算'))

        configure_current(server,
                          assets=current_assets(server.base_url, ipk_digest='sha256:' + h(2)))
        current_case('ipk digest 与本地实算不符 → 失败', False, server,
                     packages_dir=str(pkgs), contains=('digest 不一致', IPK_NAME, '本地实算'))

        wrong_apk_dir = write_packages(td / 'wrong-apk', apk_bytes=b'locally different apk bytes')
        configure_current(server)
        current_case('本地 apk 文件内容与 Release digest 不符 → 失败', False, server,
                     packages_dir=str(wrong_apk_dir),
                     contains=('digest 不一致', APK_NAME, '本地实算'))

        miss_apk_dir = write_packages(td / 'missing-apk', include_apk=False)
        configure_current(server)
        current_case('本地核心包 apk 文件缺失 → 失败', False, server,
                     packages_dir=str(miss_apk_dir),
                     contains=('本地核心包文件缺失或无法读取', APK_NAME))

        miss_ipk_dir = write_packages(td / 'missing-ipk', include_ipk=False)
        configure_current(server)
        current_case('本地核心包 ipk 文件缺失 → 失败', False, server,
                     packages_dir=str(miss_ipk_dir),
                     contains=('本地核心包文件缺失或无法读取', IPK_NAME))

        assets = current_assets(server.base_url, apk_digest=None, ipk_digest=None)
        configure_current(server, assets=assets,
                          downloads={APK_NAME: APK_BYTES, IPK_NAME: IPK_BYTES})
        current_case('digest 均为 None：下载两核心包实算匹配 → 通过', True, server,
                     packages_dir=str(pkgs), token='local-test-token')
        reqs = list(server.requests)
        dl = [r for r in reqs if r['path'].startswith('/download/')]
        expect('下载回退满足 apk/ipk 两个附件且带 UA / Bearer / 二进制 Accept',
               {r['path'] for r in dl} == {'/download/' + APK_NAME, '/download/' + IPK_NAME}
               and all(r['headers'].get('user-agent') == tool.USER_AGENT for r in dl)
               and all(r['headers'].get('authorization') == 'Bearer local-test-token' for r in dl)
               and all(r['headers'].get('accept') == 'application/octet-stream' for r in dl),
               repr([(r['path'], r['headers']) for r in dl])[:900])

        assets = current_assets(server.base_url, apk_digest='', ipk_digest=None)
        configure_current(server, assets=assets)
        current_case('apk digest 为空字符串、ipk digest 为 None → 均回退下载并通过', True, server,
                     packages_dir=str(pkgs))

        assets = current_assets(server.base_url, apk_digest=None, ipk_digest=None)
        configure_current(server, assets=assets, downloads={APK_NAME: b'tampered apk payload'})
        current_case('digest 为 None 时 apk 下载内容哈希不符 → 失败', False, server,
                     packages_dir=str(pkgs), contains=('下载内容 sha256 不一致', APK_NAME))

        configure_current(server, assets=assets, downloads={IPK_NAME: b'tampered ipk payload'})
        current_case('digest 为 None 时 ipk 下载内容哈希不符 → 失败', False, server,
                     packages_dir=str(pkgs), contains=('下载内容 sha256 不一致', IPK_NAME))

        configure_current(server, assets=assets)
        server.download_errors[APK_NAME] = 500
        current_case('digest 为 None 时附件下载 HTTP 500 → 失败', False, server,
                     packages_dir=str(pkgs), contains=('附件下载 HTTP 500', APK_NAME))

        configure_current(server, assets=assets)
        server.drop_paths.add('/download/' + APK_NAME)
        current_case('digest 为 None 时附件下载连接断开 → 网络错误失败', False, server,
                     packages_dir=str(pkgs), contains=('附件下载网络错误',))

        for label, bad_digest in (
                ('前缀错误', 'md5:' + APK_SHA),
                ('长度不对', 'sha256:' + 'abc'),
                ('非十六进制', 'sha256:' + 'z' * 64),
                ('非字符串', 123),
        ):
            configure_current(server,
                              assets=current_assets(server.base_url, apk_digest=bad_digest))
            current_case('digest 非空但格式无法识别（%s）→ 失败' % label, False, server,
                         packages_dir=str(pkgs),
                         contains=('digest 格式无法识别', APK_NAME))


def test_verify_current_cli(server):
    print('== CLI 端到端：verify-current（真实 Python 子进程 + 本地 HTTP + 临时目录） ==')
    with temp_dir() as td:
        pkgs = write_packages(td / 'packages')
        env = subprocess_env(server.base_url)

        configure_current(server)
        r = run_cli(['--repo', 'fixture/repo', 'verify-current', '--tag', CUR_TAG,
                     '--expected-tag-sha', CUR_COMMIT.upper(),
                     '--packages-dir', '.'], env, cwd=pkgs)
        expect('CLI verify-current 成功（cwd 内 --packages-dir .）：exit 0，stdout 仅精确一行成功文案，stderr 为空',
               r.returncode == 0 and r.stdout.splitlines() == [tool.SUCCESS_CURRENT_MSG]
               and r.stderr == '',
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-300:], r.stderr[-300:]))
        reqs = list(server.requests)
        expect('CLI verify-current：--repo 顶层参数生效，请求 fixture/repo 的 ref/tag/Release',
               any(x['path'] == '/repos/fixture/repo/git/ref/tags/' + CUR_TAG for x in reqs)
               and any(x['path'] == '/repos/fixture/repo/git/tags/' + CUR_ANNOTATED_SHA
                       for x in reqs)
               and any(x['path'] == '/repos/fixture/repo/releases/tags/' + CUR_TAG
                       for x in reqs),
               repr([x['path'] for x in reqs]))

        configure_current(server)
        wrong = 'e' * 40
        r = run_cli(['--repo', 'fixture/repo', 'verify-current', '--tag', CUR_TAG,
                     '--expected-tag-sha', wrong, '--packages-dir', str(pkgs)], env)
        expect('CLI verify-current 期望 SHA 不符：exit 1，stderr 有 ✘/实际/期望 SHA，stdout 无成功文案',
               r.returncode == 1 and '✘' in r.stderr and CUR_COMMIT in r.stderr
               and wrong in r.stderr and tool.SUCCESS_CURRENT_MSG not in r.stdout,
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-300:], r.stderr[-500:]))

        configure_current(server)
        server.tag_refs.clear()
        r = run_cli(['--repo', 'fixture/repo', 'verify-current', '--tag', CUR_TAG,
                     '--packages-dir', str(pkgs)], env)
        expect('CLI verify-current tag 404：exit 1，stderr 明确 tag 不存在与 HTTP 404',
               r.returncode == 1 and '✘' in r.stderr
               and ('tag ' + CUR_TAG + ' 不存在') in r.stderr and 'HTTP 404' in r.stderr
               and tool.SUCCESS_CURRENT_MSG not in r.stdout,
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-300:], r.stderr[-500:]))

        configure_current(server, release_changes={'prerelease': True})
        r = run_cli(['--repo', 'fixture/repo', 'verify-current', '--tag', CUR_TAG,
                     '--packages-dir', str(pkgs)], env)
        expect('CLI verify-current prerelease 默认拒绝：exit 1 并提示 --allow-prerelease',
               r.returncode == 1 and '✘' in r.stderr and 'prerelease' in r.stderr
               and '--allow-prerelease' in r.stderr
               and tool.SUCCESS_CURRENT_MSG not in r.stdout,
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-300:], r.stderr[-500:]))
        r = run_cli(['--repo', 'fixture/repo', 'verify-current', '--tag', CUR_TAG,
                     '--packages-dir', str(pkgs), '--allow-prerelease'], env)
        expect('CLI verify-current --allow-prerelease：exit 0 且精确成功文案',
               r.returncode == 0 and r.stdout.splitlines() == [tool.SUCCESS_CURRENT_MSG]
               and r.stderr == '',
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-300:], r.stderr[-300:]))

        r = run_cli(['--repo', 'fixture/repo', 'verify-current'], env)
        expect('CLI verify-current 缺 --tag：argparse exit 2',
               r.returncode == 2 and '--tag' in r.stderr
               and tool.SUCCESS_CURRENT_MSG not in r.stdout,
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-200:], r.stderr[-300:]))

        assets = current_assets(server.base_url, apk_digest=None, ipk_digest=None)
        configure_current(server, assets=assets, downloads={IPK_NAME: b'wrong ipk payload'})
        r = run_cli(['--repo', 'fixture/repo', 'verify-current', '--tag', CUR_TAG,
                     '--packages-dir', str(pkgs)], env)
        expect('CLI verify-current 下载回退哈希不符：exit 1，stderr 指出下载不一致与附件名',
               r.returncode == 1 and '✘' in r.stderr
               and '下载内容 sha256 不一致' in r.stderr and IPK_NAME in r.stderr
               and tool.SUCCESS_CURRENT_MSG not in r.stdout,
               'rc=%s out=%r err=%r' % (r.returncode, r.stdout[-300:], r.stderr[-500:]))


def test_capture_pre_upload(server):
    print('== 发布前线上基线采集：独立工具离线 mock 端到端 ==')
    expect('采集工具文件存在', CAPTURE_TOOL.is_file())
    pyc_before = {str(p) for p in (ROOT / 'tools').rglob('*.pyc')}
    with temp_dir('mtun-capture-pre-upload-') as td:
        # ① 正常全新发布：main 匹配 expected，目标 tag/Release 404。
        configure_capture(server, tag_kind='none', with_target_release=False)
        out = td / 'fresh.json'
        r = run_capture(server, capture_cli(out, expected=CAP_MAIN_SHA, run_meta=True))
        d = load_capture_json(out) if out.exists() else {}
        expect('全新发布基线：exit 0、精确成功文案、complete=true',
               r.returncode == 0
               and r.stdout.strip() == '✔ 发布前线上基线已采集（complete=true，main=%s）' % CAP_MAIN_SHA
               and r.stderr == '' and d.get('complete') is True,
               'rc=%s out=%r err=%r data=%r' % (r.returncode, r.stdout[-300:], r.stderr[-300:], d))
        content_reqs = [req for req in server.requests if '/contents/dist/' in req['path']]
        main = d.get('main_dist') or {}
        expect('全新发布基线：main_dist 来自远端 commits/main，dist 请求 ref 固定为该 SHA',
               len(content_reqs) == 2
               and all(req['query'].get('ref') == [CAP_MAIN_SHA] for req in content_reqs)
               and main.get('commit_sha') == CAP_MAIN_SHA
               and main.get('latest_txt') == 'v1.2.5'
               and main.get('latest_sha256') == hashlib.sha256(CAP_MAIN_LATEST).hexdigest()
               and main.get('sha256sums_sha256') == hashlib.sha256(CAP_MAIN_SUMS).hexdigest(),
               'content_reqs=%r main=%r' % (content_reqs, main))
        expected_genkit = {
            'generator.sh': h(201),
            'mihomo-deploy.tar.gz': h(202),
            'mihomo-deploy.zip': h(203),
        }
        expected_cf = {
            'latest_txt': 'v1.2.5',
            'latest_sha256': hashlib.sha256(CAP_CF_LATEST).hexdigest(),
            'sha256sums_sha256': hashlib.sha256(CAP_CF_SUMS).hexdigest(),
        }
        expect('全新发布基线：genkit digest 归一为小写裸 64hex，CF 字段及 404 tag/Release 正确',
               d.get('genkit_sha256') == expected_genkit
               and d.get('cf') == expected_cf
               and d.get('target_tag') == {'exists': False, 'commit_sha': None, 'object_type': None}
               and d.get('target_release') == {
                   'exists': False, 'tag_name': None, 'name': None, 'draft': None,
                   'prerelease': None, 'published_at': None, 'body_sha256': None, 'assets': {},
               },
               'genkit=%r cf=%r tag=%r release=%r' % (
                   d.get('genkit_sha256'), d.get('cf'), d.get('target_tag'), d.get('target_release')))
        try:
            cap_dt = datetime.fromisoformat(d.get('captured_at', ''))
            captured_ok = (cap_dt.utcoffset() is not None
                           and cap_dt.utcoffset().total_seconds() == 0)
        except (TypeError, ValueError):
            captured_ok = False
        expect('全新发布基线：run_id/run_attempt/source_sha/captured_at/expected/main_matches 正确',
               captured_ok
               and d.get('run_id') == CAP_RUN_ID
               and d.get('run_attempt') == CAP_RUN_ATTEMPT
               and d.get('source_commit_sha') == CAP_SOURCE_SHA
               and d.get('expected_main_sha') == CAP_MAIN_SHA
               and d.get('main_matches_expected') is True,
               'data=%r' % d)
        all_reqs = list(server.requests)
        api_reqs = [req for req in all_reqs
                    if req['path'].startswith('/repos/') and '/contents/' not in req['path']]
        cf_reqs = [req for req in all_reqs if req['path'] in ('/latest.txt', '/SHA256SUMS')]
        paths = {req['path'] for req in all_reqs}
        expect('全新发布基线：鉴权/UA、API 与 raw Accept、CF 禁缓存头及请求路由正确',
               all(req['headers'].get('authorization') == 'Bearer test-token'
                   and req['headers'].get('user-agent') == 'mtun-pre-upload-baseline'
                   for req in all_reqs)
               and all(req['headers'].get('accept') == 'application/vnd.github+json'
                       for req in api_reqs)
               and all(req['headers'].get('accept') == 'application/vnd.github.raw'
                       for req in content_reqs)
               and len(cf_reqs) == 2
               and all(req['headers'].get('cache-control') == 'no-cache'
                       and req['headers'].get('pragma') == 'no-cache' for req in cf_reqs)
               and '/repos/%s/commits/main' % REPO in paths
               and '/repos/%s/releases/tags/genkit' % CAP_GENKIT_REPO in paths,
               'paths=%r' % sorted(paths))

        # ② 已存在 annotated tag 与 Release：附件 digest 带 sha256: 前缀，body_sha256 同 normalize_release。
        configure_capture(server, tag_kind='annotated', with_target_release=True)
        out = td / 'existing.json'
        r = run_capture(server, capture_cli(out, require_complete=True))
        d = load_capture_json(out) if out.exists() else {}
        expected_body_sha = tool.normalize_release(
            copy.deepcopy(CAP_TARGET_RELEASE_RAW))['body_sha256']
        tr = d.get('target_release') or {}
        expect('已存在 tag/Release：exit 0、--require-complete 通过、complete=true',
               r.returncode == 0 and r.stderr == '' and d.get('complete') is True,
               'rc=%s out=%r err=%r data=%r' % (r.returncode, r.stdout[-300:], r.stderr[-300:], d))
        expect('已存在 tag/Release：tag 指向 commit，Release 标题/状态/正文 SHA 正确',
               d.get('target_tag') == {
                   'exists': True, 'commit_sha': CAP_TAG_COMMIT, 'object_type': 'commit'}
               and tr.get('exists') is True
               and tr.get('tag_name') == CAP_TAG
               and tr.get('name') == 'MTUN-XD v1.2.5'
               and tr.get('draft') is False and tr.get('prerelease') is False
               and tr.get('published_at') == '2026-12-29T00:00:00Z'
               and tr.get('body_sha256') == expected_body_sha,
               'tag=%r release=%r' % (d.get('target_tag'), tr))
        expected_assets = {a['name']: {
            'digest': a['digest'], 'size': a['size'], 'state': a['state']}
            for a in CAP_TARGET_RELEASE_RAW['assets']}
        expect('已存在 tag/Release：附件 sha256: 前缀 digest 未被误杀，size/state 保留',
               tr.get('assets') == expected_assets,
               'assets=%r expected=%r' % (tr.get('assets'), expected_assets))
        expect('已存在 tag/Release：未传 expected-main-sha 时 main_matches_expected=true',
               d.get('expected_main_sha') is None and d.get('main_matches_expected') is True,
               'expected=%r matched=%r' % (d.get('expected_main_sha'), d.get('main_matches_expected')))

        # ②b Release body=None 与 normalize_release 同口径（按空串）。
        configure_capture(server, tag_kind='annotated', with_target_release=True)
        server.releases[CAP_TAG]['body'] = None
        out = td / 'body-none.json'
        r = run_capture(server, capture_cli(out, expected=CAP_MAIN_SHA, require_complete=True))
        d = load_capture_json(out) if out.exists() else {}
        expect('Release 正文 None 按空串计算 body_sha256（与 normalize_release 同口径）',
               r.returncode == 0 and d.get('complete') is True
               and d.get('target_release', {}).get('body_sha256')
               == hashlib.sha256(b'').hexdigest(),
               'rc=%s body=%r err=%r' % (
                   r.returncode, d.get('target_release', {}).get('body_sha256'), r.stderr[-300:]))

        # ③ complete=False + --require-complete：JSON 先落盘、exit 1、stderr 指明不完整类别。
        def run_incomplete(name, setup, category):
            setup(server)
            out = td / (name + '.json')
            r = run_capture(server, capture_cli(out, expected=CAP_MAIN_SHA, require_complete=True))
            exists = out.exists()
            d = load_capture_json(out) if exists else {}
            ok = (r.returncode == 1 and exists and d.get('complete') is False
                  and '✘' in r.stderr and '发布前线上基线不完整，禁止继续发布' in r.stderr
                  and category in r.stderr and not r.stdout.strip())
            return ok, d, r

        def setup_missing_genkit(s):
            configure_capture(s)
            s.releases['genkit']['assets'] = [
                a for a in s.releases['genkit']['assets'] if a['name'] != 'generator.sh']

        ok, d, r = run_incomplete('missing-genkit', setup_missing_genkit, 'genkit')
        expect('genkit 缺附件 + --require-complete：写盘 complete=false、exit 1、stderr 指出 genkit',
               ok, 'rc=%s err=%r data=%r' % (r.returncode, r.stderr[-400:], d.get('complete')))

        def setup_tag_blob(s):
            configure_capture(s)
            s.tag_refs[CAP_TAG] = {
                'ref': 'refs/tags/' + CAP_TAG,
                'object': {'type': 'blob', 'sha': '6' * 40},
            }

        ok, d, r = run_incomplete('tag-blob', setup_tag_blob, 'target_tag')
        expect('目标 tag 解引用到 blob：写盘 complete=false、exit 1，object_type=blob/commit_sha=None',
               ok and d.get('target_tag') == {
                   'exists': True, 'commit_sha': None, 'object_type': 'blob'},
               'rc=%s err=%r tag=%r' % (r.returncode, r.stderr[-400:], d.get('target_tag')))

        def setup_release_digest_prefix(s):
            configure_capture(s, tag_kind='annotated', with_target_release=True)
            s.releases[CAP_TAG]['assets'][0]['digest'] = 'deadbeef'

        ok, d, r = run_incomplete('release-digest-prefix', setup_release_digest_prefix, 'target_release')
        expect('Release 附件 digest 缺 sha256: 前缀 + --require-complete：写盘 complete=false、exit 1',
               ok, 'rc=%s err=%r' % (r.returncode, r.stderr[-400:]))

        def setup_release_digest_none(s):
            configure_capture(s, tag_kind='annotated', with_target_release=True)
            s.releases[CAP_TAG]['assets'][1]['digest'] = None

        ok, d, r = run_incomplete('release-digest-none', setup_release_digest_none, 'target_release')
        expect('Release 附件 digest 为 None + --require-complete：写盘 complete=false、exit 1',
               ok, 'rc=%s err=%r' % (r.returncode, r.stderr[-400:]))

        def setup_release_name_none(s):
            configure_capture(s, tag_kind='annotated', with_target_release=True)
            s.releases[CAP_TAG]['name'] = None

        ok, d, r = run_incomplete('release-name-none', setup_release_name_none, 'target_release')
        expect('目标 Release name=None + --require-complete：写盘 complete=false、exit 1',
               ok, 'rc=%s err=%r' % (r.returncode, r.stderr[-400:]))

        def setup_tag_deep(s):
            configure_capture(s)
            shas = ['%040x' % (0xe000 + i) for i in range(11)]
            for i, sha in enumerate(shas):
                child = ({'type': 'tag', 'sha': shas[i + 1]} if i + 1 < len(shas)
                         else {'type': 'commit', 'sha': CAP_TAG_COMMIT})
                s.tag_objects[sha] = {'sha': sha, 'object': child}
            s.tag_refs[CAP_TAG] = {
                'ref': 'refs/tags/' + CAP_TAG,
                'object': {'type': 'tag', 'sha': shas[0]},
            }

        ok, d, r = run_incomplete('tag-deep', setup_tag_deep, 'target_tag')
        expect('超过 10 层 annotated tag：不死循环，object_type=tag/commit_sha=None、complete=false',
               ok and d.get('target_tag') == {
                   'exists': True, 'commit_sha': None, 'object_type': 'tag'},
               'rc=%s err=%r tag=%r' % (r.returncode, r.stderr[-400:], d.get('target_tag')))

        # ④ complete=False 但未加 --require-complete：CI 修复窗口 B 现场时仍保存基线、exit 0。
        configure_capture(server)
        server.releases['genkit']['assets'] = [
            a for a in server.releases['genkit']['assets'] if a['name'] != 'generator.sh']
        out = td / 'incomplete-no-require.json'
        r = run_capture(server, capture_cli(out, expected=CAP_MAIN_SHA))
        d = load_capture_json(out) if out.exists() else {}
        expect('complete=false 但未加 --require-complete：JSON 保存 complete=false、exit 0',
               r.returncode == 0 and r.stderr == '' and out.exists()
               and d.get('complete') is False and 'complete=false' in r.stdout,
               'rc=%s out=%r err=%r data=%r' % (r.returncode, r.stdout[-300:], r.stderr[-300:], d))

        # ⑤ expected main SHA 不一致：先写盘，再 exit 1。
        configure_capture(server)
        zero = '0' * 40
        out = td / 'expected-mismatch.json'
        r = run_capture(server, capture_cli(out, expected=zero))
        d = load_capture_json(out) if out.exists() else {}
        expect('远端 main 与 --expected-main-sha 不一致：写盘 main_matches_expected=false、exit 1',
               r.returncode == 1 and out.exists() and d.get('complete') is True
               and d.get('main_matches_expected') is False
               and CAP_MAIN_SHA in r.stderr and zero in r.stderr
               and '远端 main 在发布期间发生变动' in r.stderr
               and '禁止上传 genkit' in r.stderr and '✔' not in r.stdout,
               'rc=%s exists=%s data=%r err=%r' % (
                   r.returncode, out.exists(), d.get('main_matches_expected'), r.stderr[-500:]))

        # ⑤b expected-main-sha 忽略大小写。
        configure_capture(server)
        out = td / 'expected-upper.json'
        r = run_capture(server, capture_cli(out, expected=CAP_MAIN_SHA.upper()))
        d = load_capture_json(out) if out.exists() else {}
        expect('--expected-main-sha 忽略大小写比较',
               r.returncode == 0 and out.exists()
               and d.get('main_matches_expected') is True
               and d.get('expected_main_sha') == CAP_MAIN_SHA,
               'rc=%s err=%r data=%r' % (r.returncode, r.stderr[-300:], d))

        # ⑤c commits/main 返回非法 SHA：直接失败且不写 JSON。
        configure_capture(server, main_sha='not-a-valid-sha')
        out = td / 'bad-main-sha.json'
        r = run_capture(server, capture_cli(out, expected=CAP_MAIN_SHA))
        expect('commits/main 返回非法 SHA：exit 1、stderr 指出 40 位十六进制、未写 JSON',
               r.returncode == 1 and not out.exists()
               and '✘' in r.stderr and '40 位十六进制' in r.stderr,
               'rc=%s exists=%s err=%r' % (r.returncode, out.exists(), r.stderr[-400:]))

        # ⑥ commits/main 或 genkit API 错误 / 断连：显式非零退出。
        def run_capture_error(name, setup, fragment):
            configure_capture(server)
            setup(server)
            out = td / (name + '.json')
            r = run_capture(server, capture_cli(out, expected=CAP_MAIN_SHA))
            ok = (r.returncode == 1 and not out.exists()
                  and '✘' in r.stderr and fragment in r.stderr)
            return ok, r

        ok, r = run_capture_error(
            'main-500', lambda s: setattr(s, 'main_commit_error', 500), 'HTTP 500')
        expect('commits/main HTTP 500：exit 1、未写基线、stderr 带 ✘',
               ok, 'rc=%s err=%r' % (r.returncode, r.stderr[-400:]))

        def setup_genkit_500(s):
            s.release_errors['genkit'] = 500

        ok, r = run_capture_error('genkit-500', setup_genkit_500, 'HTTP 500')
        expect('genkit Release API HTTP 500：exit 1、未写基线、stderr 带 ✘',
               ok, 'rc=%s err=%r' % (r.returncode, r.stderr[-400:]))

        def setup_genkit_drop(s):
            s.drop_paths.add('/repos/%s/releases/tags/genkit' % CAP_GENKIT_REPO)

        ok, r = run_capture_error('genkit-drop', setup_genkit_drop, '网络错误')
        expect('genkit Release API 断连：exit 1、未写基线、stderr 带 ✘',
               ok, 'rc=%s err=%r' % (r.returncode, r.stderr[-400:]))

    # ⑦ sys.dont_write_bytecode：工具运行后 tools/__pycache__ 与脚本目录无新增 .pyc。
    pyc_after = {str(p) for p in (ROOT / 'tools').rglob('*.pyc')}
    expect('采集工具运行后 tools 目录无新增 .pyc 字节码',
           pyc_after == pyc_before, 'new=%r' % sorted(pyc_after - pyc_before))


def main():
    git = shutil.which('git')
    if not git:
        print('✘ 需要 git 才能运行基线回归')
        return 1
    server = MockGitHub().start()
    try:
        test_compare_logic()
        test_tool_identity()
        test_http_errors(server)
        test_cli_e2e(server)
        test_verify_current(server)
        test_verify_current_cli(server)
        test_capture_pre_upload(server)
    finally:
        server.stop()
    expect('MockGitHub 已停止：服务线程退出',
           server.thread is not None and not server.thread.is_alive())
    expect('MockGitHub 已停止：监听 socket 已关闭（端口释放）',
           server.httpd is not None and server.httpd.socket.fileno() == -1)
    leftovers = [d for d in CREATED_TEMP_DIRS if os.path.exists(d)]
    expect('所有测试临时目录已清理（无残留）', not leftovers, repr(leftovers))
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
