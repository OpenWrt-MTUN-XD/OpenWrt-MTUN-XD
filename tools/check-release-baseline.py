#!/usr/bin/env python3
"""发布前快照 / 发布后对账：历史 tag、上一版 Release 与保留 dist 包。

纯 Python 3 标准库 + git，不依赖 gh CLI。给 GitHub Actions 与本地 PowerShell 共用：

    python3 tools/check-release-baseline.py snapshot --prev-tag v1.2.4 --out /tmp/baseline.json
    python3 tools/check-release-baseline.py verify --baseline /tmp/baseline.json --new-tag v1.2.5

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
USER_AGENT = 'mtun-release-baseline'
SUM_RE = re.compile(r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$')


class BaselineError(Exception):
    pass


def _api_base():
    return (os.environ.get('GITHUB_API_BASE') or 'https://api.github.com').rstrip('/')


def _headers(accept):
    headers = {'User-Agent': USER_AGENT, 'Accept': accept}
    token = os.environ.get('GH_TOKEN') or os.environ.get('GITHUB_TOKEN')
    if token:
        headers['Authorization'] = 'Bearer ' + token
    return headers


def _http_get(url, accept):
    req = urllib.request.Request(url, headers=_headers(accept))
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = resp.read()
    except urllib.error.HTTPError as e:
        raise BaselineError('GitHub API HTTP %s：%s' % (e.code, url))
    except Exception as e:  # URLError / timeout / TLS / 连接重置
        raise BaselineError('GitHub API 网络错误：%s（%s）' % (e, url))
    try:
        return data.decode('utf-8')
    except UnicodeDecodeError:
        raise BaselineError('GitHub API 响应不是 UTF-8：%s' % url)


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


def fetch_release(repo, tag):
    url = '%s/repos/%s/releases/tags/%s' % (_api_base(), repo, urllib.parse.quote(tag, safe=''))
    text = _http_get(url, 'application/vnd.github+json')
    try:
        data = json.loads(text)
    except json.JSONDecodeError as e:
        raise BaselineError('Release API JSON 解析失败（%s）：%s' % (tag, e))
    return normalize_release(data)


def fetch_contents(repo, path):
    url = '%s/repos/%s/contents/%s?ref=main' % (_api_base(), repo, path)
    return _http_get(url, 'application/vnd.github.raw')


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


def verify_baseline(baseline, repo, remote, new_tag):
    if not isinstance(baseline, dict) or not isinstance(baseline.get('tags'), dict) \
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
