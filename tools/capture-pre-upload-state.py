#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""采集发布前线上状态精确基线（CI 与本地共用，纯 Python 标准库，只读 GET）。

CI 在 genkit 上传之前运行本脚本，把结果作为 artifact 保存；失败后窗口 A 恢复例外
只以本次 CI run 的 artifact 为唯一判定基线。本地也可运行，用于 §8 发布记录留档。
"""
import argparse
import hashlib
import importlib.util
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

sys.dont_write_bytecode = True

DEFAULT_REPO = 'OpenWrt-MTUN-XD/OpenWrt-MTUN-XD'
DEFAULT_GENKIT_REPO = 'OpenWrt-MTUN-XD/genkit'
DEFAULT_API_BASE = 'https://api.github.com'
DEFAULT_CF_BASE = 'https://mtun-xd.wxcircle.top'
USER_AGENT = 'mtun-pre-upload-baseline'
GENKIT_FILES = ('generator.sh', 'mihomo-deploy.tar.gz', 'mihomo-deploy.zip')
SHA256_RE = re.compile(r'^[0-9a-f]{64}$')
GIT_SHA_RE = re.compile(r'^[0-9a-fA-F]{40}$')
ASSET_DIGEST_RE = re.compile(r'^sha256:([0-9a-fA-F]{64})$', re.IGNORECASE)

_spec = importlib.util.spec_from_file_location(
    'crb', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'check-release-baseline.py'))
if _spec is None or _spec.loader is None:
    raise SystemExit('无法加载同目录 check-release-baseline.py')
crb = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(crb)


class CaptureError(Exception):
    """采集过程中的显式错误。"""


class HttpStatusError(CaptureError):
    def __init__(self, message, status):
        super().__init__(message)
        self.status = status


def valid_sha256(value):
    return isinstance(value, str) and SHA256_RE.match(value) is not None


def valid_git_sha(value):
    return isinstance(value, str) and GIT_SHA_RE.match(value) is not None


def valid_asset_digest(asset):
    if not isinstance(asset, dict):
        return False
    digest = asset.get('digest')
    return isinstance(digest, str) and ASSET_DIGEST_RE.match(digest) is not None


def _api_base():
    return (os.environ.get('GITHUB_API_BASE') or DEFAULT_API_BASE).rstrip('/')


def _cf_base():
    return (os.environ.get('CF_BASE_URL') or DEFAULT_CF_BASE).rstrip('/')


def _headers(accept, cache=False):
    headers = {'User-Agent': USER_AGENT, 'Accept': accept}
    token = os.environ.get('GITHUB_TOKEN') or os.environ.get('GH_TOKEN')
    if token:
        headers['Authorization'] = 'Bearer ' + token
    if cache:
        headers['Cache-Control'] = 'no-cache'
        headers['Pragma'] = 'no-cache'
    return headers


def http_get(url, accept, *, what, cache=False):
    req = urllib.request.Request(url, headers=_headers(accept, cache=cache))
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.read()
    except urllib.error.HTTPError as e:
        raise HttpStatusError('%s HTTP %s：%s' % (what, e.code, url), e.code)
    except Exception as e:  # URLError / timeout / TLS / 连接重置
        raise CaptureError('%s 网络错误：%s（%s）' % (what, e, url))


def get_json(url, what):
    data = http_get(url, 'application/vnd.github+json', what=what)
    try:
        obj = json.loads(data.decode('utf-8'))
    except (UnicodeDecodeError, json.JSONDecodeError) as e:
        raise CaptureError('%s JSON 解析失败：%s（%s）' % (what, e, url))
    if not isinstance(obj, dict):
        raise CaptureError('%s 返回的不是 JSON 对象：%s' % (what, url))
    return obj


def _sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def _decode_text(data, what):
    try:
        return data.decode('utf-8')
    except UnicodeDecodeError as e:
        raise CaptureError('%s 不是 UTF-8：%s' % (what, e))


def _read_contents(repo, path, main_sha):
    ref = urllib.parse.quote(main_sha, safe='')
    url = '%s/repos/%s/contents/%s?ref=%s' % (_api_base(), repo, path, ref)
    return http_get(url, 'application/vnd.github.raw', what='读取 dist/%s' % path)


def _capture_main(repo):
    commit = get_json('%s/repos/%s/commits/main' % (_api_base(), repo), '远端 main commit')
    raw_sha = commit.get('sha')
    if not valid_git_sha(raw_sha):
        raise CaptureError('远端 main commit SHA 非法（应为 40 位十六进制）：%r' % (raw_sha,))
    main_sha = raw_sha.lower()
    latest_bytes = _read_contents(repo, 'dist/latest.txt', main_sha)
    sums_bytes = _read_contents(repo, 'dist/SHA256SUMS', main_sha)
    latest_txt = _decode_text(latest_bytes, 'main dist/latest.txt').strip()
    latest_sha = _sha256_bytes(latest_bytes)
    sums_sha = _sha256_bytes(sums_bytes)
    main_complete = (valid_git_sha(main_sha) and bool(latest_txt)
                     and valid_sha256(latest_sha) and valid_sha256(sums_sha))
    main_dist = {
        'commit_sha': main_sha,
        'latest_txt': latest_txt,
        'latest_sha256': latest_sha,
        'sha256sums_sha256': sums_sha,
    }
    return main_dist, main_complete


def _capture_cf():
    cf_base = _cf_base()
    latest_bytes = http_get(cf_base + '/latest.txt', 'text/plain',
                            what='读取 CF latest.txt', cache=True)
    sums_bytes = http_get(cf_base + '/SHA256SUMS', 'text/plain',
                          what='读取 CF SHA256SUMS', cache=True)
    latest_txt = _decode_text(latest_bytes, 'CF latest.txt').strip()
    latest_sha = _sha256_bytes(latest_bytes)
    sums_sha = _sha256_bytes(sums_bytes)
    cf_complete = bool(latest_txt) and valid_sha256(latest_sha) and valid_sha256(sums_sha)
    cf = {
        'latest_txt': latest_txt,
        'latest_sha256': latest_sha,
        'sha256sums_sha256': sums_sha,
    }
    return cf, cf_complete


def _capture_genkit(genkit_repo):
    rel = get_json('%s/repos/%s/releases/tags/genkit' % (_api_base(), genkit_repo),
                   'genkit Release')
    by_name = {a['name']: a for a in (rel.get('assets') or []) if isinstance(a, dict) and a.get('name')}
    files = {}
    for fn in GENKIT_FILES:
        asset = by_name.get(fn)
        digest = (asset or {}).get('digest') or ''
        if valid_asset_digest(asset):
            files[fn] = ASSET_DIGEST_RE.match(digest).group(1).lower()
        else:
            files[fn] = None
    return files


def _deref_target_tag(repo, tag):
    encoded = urllib.parse.quote(tag, safe='')
    try:
        ref = get_json('%s/repos/%s/git/ref/tags/%s' % (_api_base(), repo, encoded), '目标 tag ref')
    except HttpStatusError as e:
        if e.status == 404:
            return {'exists': False, 'commit_sha': None, 'object_type': None}
        raise
    obj = ref.get('object') or {}
    otype, obj_sha = obj.get('type'), obj.get('sha')
    depth = 0
    while otype == 'tag' and depth < 10 and isinstance(obj_sha, str) and obj_sha:
        tag_obj = get_json('%s/repos/%s/git/tags/%s' % (
            _api_base(), repo, urllib.parse.quote(obj_sha, safe='')), '目标 annotated tag 对象')
        obj = tag_obj.get('object') or {}
        otype, obj_sha = obj.get('type'), obj.get('sha')
        depth += 1
    commit_sha = obj_sha.lower() if otype == 'commit' and valid_git_sha(obj_sha) else None
    return {'exists': True, 'commit_sha': commit_sha, 'object_type': otype}


def _capture_target_release(repo, tag):
    encoded = urllib.parse.quote(tag, safe='')
    try:
        raw = get_json('%s/repos/%s/releases/tags/%s' % (_api_base(), repo, encoded), '目标 Release')
    except HttpStatusError as e:
        if e.status == 404:
            return ({
                'exists': False, 'tag_name': None, 'name': None, 'draft': None,
                'prerelease': None, 'published_at': None, 'body_sha256': None, 'assets': {},
            }, True)
        raise
    norm = crb.normalize_release(raw)
    raw_assets = {a['name']: a for a in (raw.get('assets') or []) if isinstance(a, dict) and a.get('name')}
    assets = {}
    for name, info in norm['assets'].items():
        merged = dict(info)
        merged['state'] = (raw_assets.get(name) or {}).get('state')
        assets[name] = merged
    state = {
        'exists': True,
        'tag_name': norm['tag_name'],
        'name': raw.get('name'),
        'draft': norm['draft'],
        'prerelease': norm['prerelease'],
        'published_at': norm['published_at'],
        'body_sha256': norm['body_sha256'],
        'assets': assets,
    }
    assets_ok = all(valid_asset_digest(v) for v in assets.values())
    complete = (isinstance(state['tag_name'], str) and isinstance(state['name'], str)
                and isinstance(state['draft'], bool) and isinstance(state['prerelease'], bool)
                and bool(state['published_at']) and valid_sha256(state['body_sha256'])
                and assets_ok)
    return state, complete


def capture_state(*, repo, genkit_repo, tag, expected_main_sha=None,
                  run_id=None, run_attempt=None, source_sha=None):
    main_dist, main_complete = _capture_main(repo)
    cf, cf_complete = _capture_cf()
    genkit_files = _capture_genkit(genkit_repo)
    tag_state = _deref_target_tag(repo, tag)
    rel_state, rel_complete = _capture_target_release(repo, tag)

    tag_complete = (not tag_state['exists']) or (
        tag_state.get('object_type') == 'commit' and valid_git_sha(tag_state.get('commit_sha')))
    genkit_ok = all(valid_sha256(v) for v in genkit_files.values())
    complete = bool(genkit_ok and tag_complete and cf_complete and main_complete and rel_complete)
    main_matches_expected = (True if expected_main_sha is None
                             else main_dist['commit_sha'].lower() == expected_main_sha.lower())

    doc = {
        'complete': complete,
        'run_id': run_id,
        'run_attempt': run_attempt,
        'source_commit_sha': source_sha,
        'captured_at': datetime.now(timezone.utc).isoformat(),
        'expected_main_sha': expected_main_sha.lower() if expected_main_sha else None,
        'main_matches_expected': main_matches_expected,
        'genkit_sha256': genkit_files,
        'cf': cf,
        'main_dist': main_dist,
        'target_tag': tag_state,
        'target_release': rel_state,
    }
    checks = {
        'genkit': genkit_ok,
        'target_tag': tag_complete,
        'cf': cf_complete,
        'main_dist': main_complete,
        'target_release': rel_complete,
    }
    return doc, checks


def _write_json(out_path, doc):
    parent = os.path.dirname(os.path.abspath(out_path))
    os.makedirs(parent, exist_ok=True)
    with open(out_path, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(doc, f, ensure_ascii=False, indent=2)
        f.write('\n')


def _expected_sha(value):
    if not valid_git_sha(value):
        raise argparse.ArgumentTypeError('必须是 40 位十六进制 SHA')
    return value


def build_parser():
    parser = argparse.ArgumentParser(
        description='采集发布前线上状态基线（CI genkit 上传前硬门禁 / 本地留档）')
    parser.add_argument('--tag', required=True, help='本次目标 tag，如 v1.2.5')
    parser.add_argument('--out', required=True, help='输出 JSON 路径（父目录自动创建）')
    parser.add_argument('--repo', default=DEFAULT_REPO, help='主仓库 owner/repo')
    parser.add_argument('--genkit-repo', default=DEFAULT_GENKIT_REPO, help='genkit 仓库 owner/repo')
    parser.add_argument('--expected-main-sha', type=_expected_sha,
                        help='期望的远端 main SHA（source SHA）；不匹配则写盘后 exit 1')
    parser.add_argument('--require-complete', action='store_true',
                        help='complete=false 时在写盘后 exit 1')
    parser.add_argument('--run-id', help='GitHub Actions run ID（原样记录）')
    parser.add_argument('--run-attempt', help='GitHub Actions run attempt（原样记录）')
    parser.add_argument('--source-sha', help='source commit SHA（原样记录）')
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    try:
        doc, checks = capture_state(
            repo=args.repo,
            genkit_repo=args.genkit_repo,
            tag=args.tag,
            expected_main_sha=args.expected_main_sha,
            run_id=args.run_id,
            run_attempt=args.run_attempt,
            source_sha=args.source_sha,
        )
        _write_json(args.out, doc)
    except Exception as e:
        print('✘ 采集发布前线上基线失败：%s' % e, file=sys.stderr)
        return 1

    rc = 0
    if args.expected_main_sha is not None and not doc['main_matches_expected']:
        print('✘ 远端 main SHA 不匹配：实际 %s，预期 source SHA %s；'
              '远端 main 在发布期间发生变动，禁止上传 genkit'
              % (doc['main_dist']['commit_sha'], args.expected_main_sha.lower()), file=sys.stderr)
        rc = 1
    if args.require_complete and not doc['complete']:
        missing = [k for k, ok in checks.items() if not ok]
        print('✘ 发布前线上基线不完整，禁止继续发布：%s' % ', '.join(missing), file=sys.stderr)
        rc = 1
    if rc:
        return rc
    print('✔ 发布前线上基线已采集（complete=%s，main=%s）'
          % ('true' if doc['complete'] else 'false', doc['main_dist']['commit_sha']))
    return 0


if __name__ == '__main__':
    try:
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
        sys.stderr.reconfigure(encoding='utf-8', errors='replace')
    except Exception:
        pass
    sys.exit(main())
