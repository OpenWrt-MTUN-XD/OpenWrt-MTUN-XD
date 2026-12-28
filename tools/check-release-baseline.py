#!/usr/bin/env python3
"""发布前快照 / 发布后对账：历史 tag、上一版 Release 与保留 dist 包。

纯 Python 3 标准库 + git，不依赖 gh CLI。给 GitHub Actions 与本地 PowerShell 共用：

    python3 tools/check-release-baseline.py snapshot --prev-tag v1.2.4 --out /tmp/baseline.json
    python3 tools/check-release-baseline.py verify --baseline /tmp/baseline.json --new-tag v1.2.5
    python3 tools/check-release-baseline.py --repo OWNER/REPO verify-current --tag v1.2.5 \
        --expected-tag-sha <commit_sha> --packages-dir .

verify-current 只读校验当前发布：tag 解引用到 commit、可选期望 commit、Release 非
draft/非 prerelease、核心 apk/ipk 附件 digest（缺失时回退下载实算）。snapshot 生成的
基线 JSON 记录生成时脚本的 tool_sha256，verify 在读取远端数据前先核对脚本身份。

测试时可用 GITHUB_API_BASE 覆盖 API 源（例如 http://127.0.0.1:PORT）；正式使用默认
https://api.github.com。
"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

DEFAULT_REPO = 'OpenWrt-MTUN-XD/OpenWrt-MTUN-XD'
DEFAULT_REMOTE = 'origin'
SUCCESS_MSG = '✔ 历史 tag、上一版 Release 与保留 dist 包对账通过'
SUCCESS_CURRENT_MSG = '✔ 当前发布制品校验通过（tag / Release / 核心包 digest）'
USER_AGENT = 'mtun-release-baseline'
SUM_RE = re.compile(r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$')
DIGEST_RE = re.compile(r'^sha256:([0-9a-fA-F]{64})$', re.IGNORECASE)
CORE_APK_TEMPLATE = 'luci-app-mtun-xd-%s.apk'
CORE_IPK_TEMPLATE = 'luci-app-mtun-xd_%s_all.ipk'
MAX_TAG_DEREF = 10


class BaselineError(Exception):
    def __init__(self, message, status=None):
        super().__init__(message)
        self.status = status


def _api_base():
    return (os.environ.get('GITHUB_API_BASE') or 'https://api.github.com').rstrip('/')


def _headers(accept):
    headers = {'User-Agent': USER_AGENT, 'Accept': accept}
    token = os.environ.get('GH_TOKEN') or os.environ.get('GITHUB_TOKEN')
    if token:
        headers['Authorization'] = 'Bearer ' + token
    return headers


def tool_sha256():
    """当前脚本文件字节的 SHA-256：基线 JSON 用它将基线与生成它的脚本身份绑定。"""
    try:
        with open(os.path.abspath(__file__), 'rb') as f:
            return hashlib.sha256(f.read()).hexdigest()
    except OSError as e:
        raise BaselineError('无法读取当前脚本以计算 tool_sha256：%s' % e)


def _http_get(url, accept):
    req = urllib.request.Request(url, headers=_headers(accept))
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = resp.read()
    except urllib.error.HTTPError as e:
        raise BaselineError('GitHub API HTTP %s：%s' % (e.code, url), status=e.code)
    except Exception as e:  # URLError / timeout / TLS / 连接重置
        raise BaselineError('GitHub API 网络错误：%s（%s）' % (e, url))
    try:
        return data.decode('utf-8')
    except UnicodeDecodeError:
        raise BaselineError('GitHub API 响应不是 UTF-8：%s' % url)


def _http_get_json(url, what):
    text = _http_get(url, 'application/vnd.github+json')
    try:
        data = json.loads(text)
    except json.JSONDecodeError as e:
        raise BaselineError('%s JSON 解析失败：%s（%s）' % (what, e, url))
    if not isinstance(data, dict):
        raise BaselineError('%s 返回的不是 JSON 对象：%s' % (what, url))
    return data


def _http_download(url):
    """下载 Release 附件二进制；带认证 header，复用 30 秒超时与统一错误包装。"""
    req = urllib.request.Request(url, headers=_headers('application/octet-stream'))
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.read()
    except urllib.error.HTTPError as e:
        raise BaselineError('Release 附件下载 HTTP %s：%s' % (e.code, url), status=e.code)
    except Exception as e:  # URLError / timeout / TLS / 连接重置
        raise BaselineError('Release 附件下载网络错误：%s（%s）' % (e, url))


def remote_tags(remote):
    """返回 {完整 tag ref（含 ^{} 解引用行）: sha}。"""
    try:
        r = subprocess.run(['git', 'ls-remote', '--tags', remote],
                           capture_output=True, text=True, encoding='utf-8', errors='replace')
    except OSError as e:
        raise BaselineError('执行 git ls-remote 失败：%s' % e)
    if r.returncode != 0:
        raise BaselineError('git ls-remote --tags %s 失败（rc=%s）：%s'
                            % (remote, r.returncode, (r.stderr or '').strip()[:300]))
    tags = {}
    for line in r.stdout.splitlines():
        if not line.strip():
            continue
        if '\t' not in line:
            raise BaselineError('无法解析 git ls-remote 输出：%s' % line[:160])
        sha, ref = line.split('\t', 1)
        ref = ref.strip()
        if not ref.startswith('refs/tags/'):
            continue
        tags[ref] = sha.strip()
    return dict(sorted(tags.items()))


def normalize_release(data):
    """Release 的六个稳定字段：正文只留 sha256，资产按名称索引。"""
    if not isinstance(data, dict):
        raise BaselineError('Release API 返回的不是 JSON 对象')
    raw_assets = data.get('assets') or []
    if not isinstance(raw_assets, list):
        raise BaselineError('Release assets 不是数组')
    assets = {}
    for a in raw_assets:
        if not isinstance(a, dict) or not a.get('name'):
            raise BaselineError('Release assets 条目缺少 name')
        assets[a['name']] = {'digest': a.get('digest'), 'size': a.get('size')}
    body = data.get('body')
    if body is None:
        body = ''
    if not isinstance(body, str):
        raise BaselineError('Release body 不是字符串')
    return {
        'tag_name': data.get('tag_name'),
        'published_at': data.get('published_at'),
        'draft': data.get('draft'),
        'prerelease': data.get('prerelease'),
        'body_sha256': hashlib.sha256(body.encode('utf-8')).hexdigest(),
        'assets': dict(sorted(assets.items())),
    }


def _fetch_release_raw(repo, tag):
    """拉取原始 Release JSON 对象（含 draft/prerelease/assets 等原始字段）。"""
    url = '%s/repos/%s/releases/tags/%s' % (_api_base(), repo, urllib.parse.quote(tag, safe=''))
    text = _http_get(url, 'application/vnd.github+json')
    try:
        data = json.loads(text)
    except json.JSONDecodeError as e:
        raise BaselineError('Release API JSON 解析失败（%s）：%s' % (tag, e))
    if not isinstance(data, dict):
        raise BaselineError('Release API 返回的不是 JSON 对象（%s）' % tag)
    return data


def fetch_release(repo, tag):
    data = _fetch_release_raw(repo, tag)
    return normalize_release(data)


def fetch_contents(repo, path):
    url = '%s/repos/%s/contents/%s?ref=main' % (_api_base(), repo, path)
    return _http_get(url, 'application/vnd.github.raw')


def _fetch_tag_object(repo, tag, sha):
    """读取 annotated tag 对象，返回其指向对象的 (type, sha)。"""
    url = '%s/repos/%s/git/tags/%s' % (_api_base(), repo, urllib.parse.quote(sha, safe=''))
    try:
        data = _http_get_json(url, 'Tag object API')
    except BaselineError as e:
        if e.status == 404:
            raise BaselineError('tag %s 的解引用对象 %s 不存在（HTTP 404）' % (tag, sha))
        raise
    obj = data.get('object')
    if not isinstance(obj, dict) or not isinstance(obj.get('type'), str) or not obj.get('type') \
            or not isinstance(obj.get('sha'), str) or not obj.get('sha'):
        raise BaselineError('tag %s（%s）的对象响应缺少 object.type/object.sha' % (tag, sha))
    return obj['type'], obj['sha']


def resolve_tag_commit(repo, tag):
    """把 tag 解引用到 commit：支持轻量 tag 与最多 10 层 annotated tag。"""
    url = '%s/repos/%s/git/ref/tags/%s' % (_api_base(), repo, urllib.parse.quote(tag, safe=''))
    try:
        ref = _http_get_json(url, 'Tag ref API')
    except BaselineError as e:
        if e.status == 404:
            raise BaselineError('tag %s 不存在（HTTP 404，git ref 未找到）：%s' % (tag, e))
        raise
    obj = ref.get('object')
    if not isinstance(obj, dict) or not isinstance(obj.get('type'), str) or not obj.get('type') \
            or not isinstance(obj.get('sha'), str) or not obj.get('sha'):
        raise BaselineError('tag %s 的 git ref 响应缺少 object.type/object.sha' % tag)
    otype, sha = obj['type'], obj['sha']
    derefs = 0
    while True:
        if otype == 'commit':
            return sha
        if otype != 'tag':
            raise BaselineError('tag %s 解引用后不是 commit（实际 type=%r，sha=%s）'
                                % (tag, otype, sha))
        if derefs >= MAX_TAG_DEREF:
            raise BaselineError('tag %s 解引用超过 %d 层仍未到达 commit' % (tag, MAX_TAG_DEREF))
        otype, sha = _fetch_tag_object(repo, tag, sha)
        derefs += 1


def parse_sha256sums(text):
    sums = {}
    for i, line in enumerate(text.splitlines(), 1):
        if not line.strip():
            continue
        m = SUM_RE.match(line.strip())
        if not m:
            raise BaselineError('SHA256SUMS 第 %d 行格式无法解析：%s' % (i, line[:120]))
        name = m.group(2).strip()
        digest = m.group(1).lower()
        if name in sums and sums[name] != digest:
            raise BaselineError('SHA256SUMS 同名文件哈希冲突：%s' % name)
        sums[name] = digest
    return dict(sorted(sums.items()))


def take_snapshot(repo, remote, prev_tag):
    tags = remote_tags(remote)
    prev_release = fetch_release(repo, prev_tag)
    latest_txt = fetch_contents(repo, 'dist/latest.txt').strip()
    if not latest_txt:
        raise BaselineError('main 的 dist/latest.txt 为空，无法记录基线')
    sums = parse_sha256sums(fetch_contents(repo, 'dist/SHA256SUMS'))
    return {
        'repo': repo,
        'remote': remote,
        'prev_tag': prev_tag,
        'tags': tags,
        'prev_release': prev_release,
        'baseline_latest_txt': latest_txt,
        'sha256sums': sums,
        'tool_sha256': tool_sha256(),
    }


def _diff_tags(base, current):
    lines = []
    for ref in sorted(set(base) - set(current)):
        lines.append('  tag 缺失：%s（基线 %s）' % (ref, base[ref]))
    for ref in sorted(set(current) - set(base)):
        lines.append('  tag 多出：%s（当前 %s）' % (ref, current[ref]))
    for ref in sorted(set(base) & set(current)):
        if base[ref] != current[ref]:
            lines.append('  tag 指向变化：%s（基线 %s → 当前 %s）' % (ref, base[ref], current[ref]))
    return lines


def _diff_release(base, current):
    lines = []
    for field in ('tag_name', 'published_at', 'draft', 'prerelease', 'body_sha256'):
        if base.get(field) != current.get(field):
            lines.append('  Release.%s：基线 %r → 当前 %r' % (field, base.get(field), current.get(field)))
    ba = base.get('assets') or {}
    ca = current.get('assets') or {}
    for name in sorted(set(ba) - set(ca)):
        lines.append('  Release 附件缺失：%s' % name)
    for name in sorted(set(ca) - set(ba)):
        lines.append('  Release 附件多出：%s' % name)
    for name in sorted(set(ba) & set(ca)):
        for field in ('digest', 'size'):
            if ba[name].get(field) != ca[name].get(field):
                lines.append('  Release 附件 %s.%s：基线 %r → 当前 %r'
                             % (name, field, ba[name].get(field), ca[name].get(field)))
    return lines


def _check_tool_identity(baseline):
    current = tool_sha256()
    recorded = baseline.get('tool_sha256') if isinstance(baseline, dict) else None
    if not isinstance(recorded, str) or not recorded.strip():
        raise BaselineError(
            '基线 JSON 缺少 tool_sha256，无法确认基线脚本身份（当前脚本 sha256=%s）；'
            '无法确认基线由哪个版本的脚本生成，拒绝继续，请用当前脚本重新 snapshot' % current)
    if recorded.strip().lower() != current.lower():
        raise BaselineError(
            '基线脚本 SHA-256 不一致：基线 tool_sha256=%s，当前脚本 sha256=%s；'
            '基线脚本在快照与对账之间被改动或无法确认身份，拒绝继续（请用当前脚本重新 snapshot）'
            % (recorded, current))


def verify_baseline(baseline, repo, remote, new_tag):
    if not isinstance(baseline, dict):
        raise BaselineError('基线 JSON 缺少必要字段（tags/prev_release/sha256sums/baseline_latest_txt/prev_tag）')
    # 先确认基线确实由当前脚本生成，再读取任何 tag / Release / dist 数据。
    _check_tool_identity(baseline)
    if not isinstance(baseline.get('tags'), dict) \
            or not isinstance(baseline.get('prev_release'), dict) \
            or not isinstance(baseline.get('sha256sums'), dict) \
            or not isinstance(baseline.get('baseline_latest_txt'), str) \
            or not isinstance(baseline.get('prev_tag'), str):
        raise BaselineError('基线 JSON 缺少必要字段（tags/prev_release/sha256sums/baseline_latest_txt/prev_tag）')
    errors = []
    current_tags = remote_tags(remote)
    current_tags.pop('refs/tags/' + new_tag, None)
    current_tags.pop('refs/tags/' + new_tag + '^{}', None)
    td = _diff_tags(baseline['tags'], current_tags)
    if td:
        errors += ['历史 tag 与基线不一致（本次新 tag 之外不允许变化）：'] + td

    current_release = fetch_release(repo, baseline['prev_tag'])
    rd = _diff_release(baseline['prev_release'], current_release)
    if rd:
        errors += ['上一版 Release 与基线不一致（%s）：' % baseline['prev_tag']] + rd

    latest_txt = fetch_contents(repo, 'dist/latest.txt').strip()
    sums = parse_sha256sums(fetch_contents(repo, 'dist/SHA256SUMS'))
    if latest_txt != new_tag:
        errors.append('  当前 main 的 dist/latest.txt=%r，期望新版本 %r' % (latest_txt, new_tag))
    base_latest = baseline['baseline_latest_txt'].strip()
    base_ver = base_latest.lstrip('v')
    if not base_ver:
        errors.append('  基线 baseline_latest_txt 为空，无法确定旧当前版保留包')
    else:
        retained = [name for name in baseline['sha256sums'] if base_ver in name]
        for name in sorted(retained):
            want = baseline['sha256sums'][name]
            if name not in sums:
                errors.append('  基线版本 %s 的保留包已在 main SHA256SUMS 消失：%s' % (base_latest, name))
            elif sums[name] != want:
                errors.append('  基线版本 %s 的保留包哈希变化：%s（基线 %s → 当前 %s）'
                              % (base_latest, name, want, sums[name]))
    if errors:
        raise BaselineError('\n'.join(errors))
    print(SUCCESS_MSG)
    return 0


def _sha256_file(path):
    digest = hashlib.sha256()
    try:
        with open(path, 'rb') as f:
            for chunk in iter(lambda: f.read(1024 * 1024), b''):
                digest.update(chunk)
    except OSError as e:
        raise BaselineError('本地核心包文件缺失或无法读取：%s（%s）' % (path, e))
    return digest.hexdigest()


def _assets_by_name(release, tag):
    raw_assets = release.get('assets')
    if raw_assets is None:
        raw_assets = []
    if not isinstance(raw_assets, list):
        raise BaselineError('Release assets 不是数组（%s）' % tag)
    assets = {}
    duplicates = []
    for a in raw_assets:
        if not isinstance(a, dict) or not isinstance(a.get('name'), str) or not a.get('name'):
            raise BaselineError('Release assets 条目缺少 name（%s）' % tag)
        name = a['name']
        if name in assets:
            duplicates.append(name)
            continue
        assets[name] = a
    if duplicates:
        raise BaselineError('Release 存在重名附件（同名附件必须唯一）：%s'
                            % '、'.join(sorted(set(duplicates))))
    return assets


def _verify_asset_digest(asset, name, local_digest):
    raw_digest = asset.get('digest')
    if raw_digest is not None and not isinstance(raw_digest, str):
        raise BaselineError('Release 附件 %s 的 digest 格式无法识别：%r' % (name, raw_digest))
    digest_text = raw_digest.strip() if isinstance(raw_digest, str) else ''
    if digest_text:
        m = DIGEST_RE.match(digest_text)
        if not m:
            raise BaselineError('Release 附件 %s 的 digest 格式无法识别：%r'
                                '（应为 sha256:<64 位十六进制>）' % (name, raw_digest))
        remote_digest = m.group(1).lower()
        if remote_digest != local_digest:
            raise BaselineError('核心包 digest 不一致：%s（Release sha256:%s，本地实算 %s）'
                                % (name, remote_digest, local_digest))
        return
    # digest 为空/None：回退下载附件二进制并实算 SHA-256。
    url = asset.get('browser_download_url')
    if not isinstance(url, str) or not url:
        raise BaselineError('Release 附件 %s 的 digest 为空且缺少 browser_download_url，无法下载校验'
                            % name)
    data = _http_download(url)
    got = hashlib.sha256(data).hexdigest()
    if got != local_digest:
        raise BaselineError('核心包下载内容 sha256 不一致：%s（下载实算 sha256:%s，本地实算 %s）'
                            % (name, got, local_digest))


def verify_current(repo, tag, expected_tag_sha=None, packages_dir=None, allow_prerelease=False):
    """只读校验当前发布的 tag / Release / 核心包 digest。"""
    commit_sha = resolve_tag_commit(repo, tag)
    if expected_tag_sha is not None:
        expected = expected_tag_sha.strip()
        if commit_sha.lower() != expected.lower():
            raise BaselineError('tag %s 的 commit SHA 与期望不一致：实际 %s，期望 %s'
                                % (tag, commit_sha, expected_tag_sha))

    try:
        release = _fetch_release_raw(repo, tag)
    except BaselineError as e:
        if e.status == 404:
            raise BaselineError('Release %s 不存在（HTTP 404）：%s' % (tag, e))
        raise
    tag_name = release.get('tag_name')
    if tag_name != tag:
        raise BaselineError('Release tag_name 与请求 tag 不符：Release=%r，期望=%r'
                            % (tag_name, tag))
    draft = release.get('draft')
    if draft is not False:
        if draft is True:
            raise BaselineError('Release %s 仍为 draft（未发布），拒绝通过' % tag)
        raise BaselineError('Release %s 的 draft 字段不是布尔值 false：%r' % (tag, draft))
    prerelease = release.get('prerelease')
    if prerelease is not False:
        if prerelease is True:
            if not allow_prerelease:
                raise BaselineError(
                    'Release %s 标记为 prerelease，默认拒绝通过（如确需校验预发布请显式加 '
                    '--allow-prerelease）' % tag)
        else:
            raise BaselineError('Release %s 的 prerelease 字段不是布尔值 false/true：%r'
                                % (tag, prerelease))

    if packages_dir is not None:
        ver = tag.lstrip('v')
        names = [CORE_APK_TEMPLATE % ver, CORE_IPK_TEMPLATE % ver]
        local_digests = {
            name: _sha256_file(os.path.join(packages_dir, name)) for name in names
        }
        assets = _assets_by_name(release, tag)
        errors = []
        for name in names:
            if name not in assets:
                errors.append('缺少核心包附件：%s' % name)
                continue
            try:
                _verify_asset_digest(assets[name], name, local_digests[name])
            except BaselineError as e:
                errors.append(str(e))
        if errors:
            raise BaselineError('核心包附件校验失败：\n'
                                + '\n'.join('  ' + line for line in errors))

    print(SUCCESS_CURRENT_MSG)
    return 0


def _write_json(path, data):
    out = os.path.abspath(path)
    parent = os.path.dirname(out)
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(out, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write('\n')
    return out


def build_parser():
    p = argparse.ArgumentParser(
        description='MTUN-XD 发布基线快照与发布后历史/tag/Release/dist 对账（纯 Python + git）')
    p.add_argument('--repo', default=DEFAULT_REPO, help='GitHub 仓库，默认 ' + DEFAULT_REPO)
    p.add_argument('--remote', default=DEFAULT_REMOTE, help='git remote 名或本地路径，默认 origin')
    sub = p.add_subparsers(dest='command', required=True)
    s = sub.add_parser('snapshot', help='生成发布前基线 JSON')
    s.add_argument('--out', required=True, help='基线 JSON 输出路径（自动创建父目录）')
    s.add_argument('--prev-tag', required=True, help='上一版 tag，例如 v1.2.4')
    v = sub.add_parser('verify', help='发布后与基线对账')
    v.add_argument('--baseline', required=True, help='基线 JSON 路径')
    v.add_argument('--new-tag', required=True, help='本次新 tag，例如 v1.2.5')
    c = sub.add_parser('verify-current', help='发布后校验当前 tag / Release / 核心包 digest')
    c.add_argument('--tag', required=True, help='本次发布 tag，例如 v1.2.5')
    c.add_argument('--expected-tag-sha', default=None,
                   help='期望的 tag 解引用 commit SHA（忽略大小写）')
    c.add_argument('--packages-dir', default=None,
                   help='本地核心包所在目录（校验 apk/ipk 附件与 digest）')
    c.add_argument('--allow-prerelease', action='store_true',
                   help='允许 Release 标记为 prerelease（默认拒绝）')
    return p


def main(argv=None):
    args = build_parser().parse_args(argv)
    try:
        if args.command == 'snapshot':
            data = take_snapshot(args.repo, args.remote, args.prev_tag)
            out = _write_json(args.out, data)
            print('✔ 基线已写入 %s（prev-tag=%s，tags=%d，SHA256SUMS=%d）'
                  % (out, args.prev_tag, len(data['tags']), len(data['sha256sums'])))
            return 0
        if args.command == 'verify':
            try:
                with open(args.baseline, encoding='utf-8') as f:
                    baseline = json.load(f)
            except (OSError, json.JSONDecodeError) as e:
                raise BaselineError('无法读取基线 JSON：%s' % e)
            return verify_baseline(baseline, args.repo, args.remote, args.new_tag)
        if args.command == 'verify-current':
            return verify_current(args.repo, args.tag,
                                  expected_tag_sha=args.expected_tag_sha,
                                  packages_dir=args.packages_dir,
                                  allow_prerelease=args.allow_prerelease)
    except BaselineError as e:
        print('✘ ' + str(e), file=sys.stderr)
        return 1
    return 2


if __name__ == '__main__':
    try:
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
        sys.stderr.reconfigure(encoding='utf-8', errors='replace')
    except Exception:
        pass
    sys.exit(main())
