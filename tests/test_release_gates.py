#!/usr/bin/env python3
"""release.yml 的 prepare / published_check 状态机本地回归。

直接提取 release.yml 里真实的 run shell，用内嵌 mock gh / git 函数覆盖状态组合；
不访问 GitHub、不运行 workflow。需要 bash（Linux CI 或 Git Bash）。
"""

import os
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WF = ROOT / '.github' / 'workflows' / 'release.yml'


def find_bash():
    found = shutil.which('bash')
    if found:
        return found
    for cand in (r'C:\Program Files\Git\usr\bin\bash.exe', r'C:\Program Files\Git\bin\bash.exe'):
        if os.path.exists(cand):
            return cand
    return None


def extract_step_run(step_id):
    lines = WF.read_text(encoding='utf-8').splitlines()
    marker = '      - id: ' + step_id
    if marker not in lines:
        raise SystemExit('release.yml 找不到 step id: %s' % step_id)
    i = lines.index(marker)
    j = i + 1
    while j < len(lines):
        stripped = lines[j].strip()
        if stripped == 'run: |':
            break
        if j > i + 1 and (stripped.startswith('- id:') or stripped.startswith('- name:')):
            raise SystemExit('step id=%s 在 run 前就结束了' % step_id)
        j += 1
    if j >= len(lines):
        raise SystemExit('step id=%s 找不到 run: |' % step_id)
    base = len(lines[j]) - len(lines[j].lstrip())
    indent = None
    out = []
    for line in lines[j + 1:]:
        if not line.strip():
            out.append('')
            continue
        cur = len(line) - len(line.lstrip())
        if cur <= base:
            break
        if indent is None:
            indent = cur
        if cur < indent:
            raise SystemExit('step id=%s 的 run 缩进异常' % step_id)
        out.append(line[indent:])
    while out and not out[-1].strip():
        out.pop()
    return '\n'.join(out) + '\n'


MOCK_PRELUDE = r'''
gh() {
  case "${1:-}" in
    api)
      case " $* " in
        *"/commits/main"*)
          if [ "${MOCK_MAIN_ERR:-0}" = 1 ]; then
            echo "gh: internal server error (HTTP 500)" >&2
            return 1
          fi
          printf '%s\n' "${MOCK_REMOTE_MAIN:-${MOCK_HEAD}}"
          return 0
          ;;
        *"/git/ref/tags/"*)
          if [ "${MOCK_TAG_ERR:-0}" = 1 ]; then
            echo "gh: internal server error (HTTP 500)" >&2
            return 1
          fi
          if [ "${MOCK_HAS_TAG:-0}" != 1 ]; then
            echo "gh: Not Found (HTTP 404)" >&2
            return 1
          fi
          case " $* " in
            *" --jq "*)
              printf '%s %s\n' "${MOCK_TAG_TYPE:-commit}" "${MOCK_TAG_REF_SHA:-${MOCK_TAG_SHA:-${MOCK_HEAD}}}"
              ;;
            *)
              printf '%s\n' '{"ref":"refs/tags/mock"}'
              ;;
          esac
          return 0
          ;;
        *"/git/tags/"*)
          if [ "${MOCK_TAG_OBJECT_ERR:-0}" = 1 ]; then
            echo "gh: internal server error (HTTP 500)" >&2
            return 1
          fi
          printf '%s %s\n' "${MOCK_TAG_NEXT_TYPE:-commit}" "${MOCK_TAG_SHA:-${MOCK_HEAD}}"
          return 0
          ;;
        *)
          echo "unexpected gh api: $*" >&2
          return 1
          ;;
      esac
      ;;
    release)
      if [ "${MOCK_REL_ERR:-0}" = 1 ]; then
        echo "gh: internal server error (HTTP 500)" >&2
        return 1
      fi
      if [ "${MOCK_HAS_REL:-0}" != 1 ]; then
        echo "gh: release not found" >&2
        return 1
      fi
      case " $* " in
        *" --json assets "*)
          case "${MOCK_CORE_STATE:-full}" in
            full) printf '%s\n' "luci-app-mtun-xd-${MOCK_VERSION}.apk" "luci-app-mtun-xd_${MOCK_VERSION}_all.ipk" ;;
            partial) printf '%s\n' "luci-app-mtun-xd-${MOCK_VERSION}.apk" ;;
            none) : ;;
          esac
          ;;
      esac
      return 0
      ;;
    *)
      echo "unexpected gh invocation: $*" >&2
      return 1
      ;;
  esac
}

git() {
  case "${1:-}" in
    show)
      case "${2:-}" in
        HEAD:dist/latest.txt)
          if [ -n "${MOCK_DIST:-}" ]; then
            printf '%s\n' "${MOCK_DIST}"
            return 0
          fi
          return 1
          ;;
        *:generator/app/state.js)
          case "${MOCK_STATE_MODE:-good}" in
            good) printf "  var APP_VERSION = 'v%s';\n" "$MOCK_VERSION" ;;
            bad) printf "  var APP_VERSION = 'v0.0.0';\n" ;;
            comment) printf "  // var APP_VERSION = 'v%s';\n" "$MOCK_VERSION" ;;
            *) return 1 ;;
          esac
          return 0
          ;;
        *:openwrt/Makefile)
          case "${MOCK_MAKE_MODE:-good}" in
            good) printf 'PKG_VERSION:=%s\n' "$MOCK_VERSION" ;;
            bad) printf 'PKG_VERSION:=0.0.0\n' ;;
            comment) printf '# PKG_VERSION:=%s\n' "$MOCK_VERSION" ;;
            *) return 1 ;;
          esac
          return 0
          ;;
        *)
          echo "unexpected git show: $*" >&2
          return 1
          ;;
      esac
      ;;
    rev-parse)
      if [ "${2:-}" = "HEAD" ]; then
        if [ "${MOCK_HEAD_ERR:-0}" = 1 ]; then
          echo "git rev-parse HEAD failed" >&2
          return 1
        fi
        printf '%s\n' "${MOCK_HEAD}"
        return 0
      fi
      echo "unexpected git rev-parse: $*" >&2
      return 1
      ;;
    cat-file)
      if [ "${MOCK_CATFILE_FAIL:-0}" = 1 ]; then
        echo "not a valid object name" >&2
        return 1
      fi
      return 0
      ;;
    merge-base)
      if [ "${MOCK_NOT_ANCESTOR:-0}" = 1 ]; then return 1; fi
      return 0
      ;;
    diff)
      case " $* " in
        *" -- install.sh "*)
          if [ "${MOCK_INSTALL_DIFF:-0}" = 1 ]; then
            echo "mock: install.sh differs from HEAD" >&2
            return 1
          fi
          return 0
          ;;
        *" :!dist "*)
          if [ "${MOCK_SRC_DIFF_ERR:-0}" = 1 ]; then
            echo "fatal: mock non-dist source-tree diff error" >&2
            return 2
          fi
          if [ "${MOCK_SRC_DIFF:-0}" = 1 ]; then
            return 1
          fi
          return 0
          ;;
        *)
          echo "unexpected git diff: $*" >&2
          return 2
          ;;
      esac
      ;;
    *)
      echo "unexpected git invocation: $*" >&2
      return 1
      ;;
  esac
}
'''


def main():
    bash = find_bash()
    if not bash:
        print('✘ 找不到 bash：请用 Git Bash 或在 PATH 中提供 bash')
        return 1
    wf_text = WF.read_text(encoding='utf-8')
    if '人工补 Release' in wf_text or '需人工补' in wf_text:
        print('✘ release.yml 仍残留「人工补 Release」旧口径')
        return 1
    prepare = extract_step_run('v')
    published = extract_step_run('chk')
    if prepare.count('python3 build.py version') != 1:
        print('✘ prepare 里找不到唯一的 python3 build.py version')
        return 1
    py = shlex.quote(Path(sys.executable).as_posix())
    prepare = prepare.replace('python3 build.py version', py + ' build.py version')

    version = subprocess.run(
        [sys.executable, 'build.py', 'version'], cwd=ROOT, capture_output=True, text=True,
        encoding='utf-8', errors='replace', check=True).stdout.strip()
    tag = 'v' + version
    mock_head = '1' * 40
    tag_obj = '2' * 40
    tag_commit = '3' * 40
    bash_dir = os.path.dirname(bash)
    base_env = os.environ.copy()
    base_env['PATH'] = bash_dir + os.pathsep + base_env.get('PATH', '')
    base_env.update({
        'GH_TOKEN': 'mock-token',
        'GITHUB_REPOSITORY': 'fixture/repo',
        'MOCK_VERSION': version,
        'GITHUB_OUTPUT': '',
        'FORCE': 'false',
        'VERSION': version,
    })

    td = tempfile.mkdtemp(prefix='mtun-release-gates-')
    results = []

    def run(kind, force='false', dist='', has_tag=0, has_rel=0, core='none',
            tag_err=0, rel_err=0, **extra):
        out_path = Path(td) / ('out-' + kind + '-' + str(len(results)) + '.txt')
        env = base_env.copy()
        env.update({
            'GITHUB_OUTPUT': out_path.as_posix(),
            'FORCE': force,
            'MOCK_DIST': dist,
            'MOCK_HAS_TAG': str(has_tag),
            'MOCK_HAS_REL': str(has_rel),
            'MOCK_CORE_STATE': core,
            'MOCK_TAG_ERR': str(tag_err),
            'MOCK_REL_ERR': str(rel_err),
            'MOCK_HEAD': mock_head,
            'MOCK_REMOTE_MAIN': mock_head,
            'MOCK_TAG_SHA': mock_head,
            'MOCK_TAG_REF_SHA': mock_head,
            'MOCK_TAG_TYPE': 'commit',
            'MOCK_TAG_NEXT_TYPE': 'commit',
            'MOCK_STATE_MODE': 'good',
            'MOCK_MAKE_MODE': 'good',
            'MOCK_HEAD_ERR': '0',
            'MOCK_MAIN_ERR': '0',
            'MOCK_TAG_OBJECT_ERR': '0',
            'MOCK_CATFILE_FAIL': '0',
            'MOCK_NOT_ANCESTOR': '0',
            'MOCK_INSTALL_DIFF': '0',
            'MOCK_SRC_DIFF': '0',
            'MOCK_SRC_DIFF_ERR': '0',
        })
        for k, v in extra.items():
            env[k] = str(v)
        script = prepare if kind == 'prepare' else published
        proc = subprocess.run(
            [bash, '-s'], input=MOCK_PRELUDE + '\n' + script, cwd=ROOT, env=env,
            capture_output=True, text=True, encoding='utf-8', errors='replace')
        outputs = {}
        if out_path.exists():
            for ln in out_path.read_text(encoding='utf-8').splitlines():
                if '=' in ln:
                    k, v = ln.split('=', 1)
                    outputs[k] = v
        return proc, outputs

    def expect(label, cond, detail=''):
        results.append((label, bool(cond)))
        print(('  ✔ ' if cond else '  ✘ ') + label + ((' | ' + detail) if detail and not cond else ''))

    def prepare_case(label, force, state, want_rc, want_release=None, contains=()):
        p, out = run('prepare', force=force, **state)
        text = (p.stdout or '') + (p.stderr or '')
        ok = p.returncode == want_rc
        if want_release is not None:
            ok = ok and out.get('release') == want_release
        else:
            ok = ok and out.get('release') != 'true'
        ok = ok and all(s in text for s in contains)
        expect(label, ok, 'rc=%s outputs=%s text=%s' % (p.returncode, out, text[-280:]))

    def published_case(label, force, state, want_rc, want_skip=None, contains=()):
        p, out = run('published_check', force=force, **state)
        text = (p.stdout or '') + (p.stderr or '')
        ok = p.returncode == want_rc
        if want_skip is not None:
            ok = ok and out.get('skip') == want_skip
        ok = ok and all(s in text for s in contains)
        expect(label, ok, 'rc=%s outputs=%s text=%s' % (p.returncode, out, text[-280:]))

    print('== prepare（force=false 正常路径 / 拒绝半发布） ==')
    prepare_case('全新版本 force=false → release=true', 'false',
                 dict(dist='v0.0.0', has_tag=0, has_rel=0, core='none'), 0, 'true')
    prepare_case('已完整发布 force=false → release=false 跳过', 'false',
                 dict(dist=tag, has_tag=1, has_rel=1, core='full'), 0, 'false')
    prepare_case('LOCKED 但 dist 非本版 force=false → 拒绝，不静默跳过', 'false',
                 dict(dist='v0.0.0', has_tag=1, has_rel=1, core='full'), 1, None,
                 ('半发布或本地抢跑',))
    prepare_case('dist-only 半发布 force=false → 拒绝（半发布或本地抢跑）', 'false',
                 dict(dist=tag, has_tag=0, has_rel=0, core='none'), 1, None,
                 ('半发布或本地抢跑', 'force=true'))
    prepare_case('tag+Release 存在但缺核心包 force=false → 拒绝', 'false',
                 dict(dist=tag, has_tag=1, has_rel=1, core='partial'), 1, None,
                 ('半发布', 'force=true'))

    print('== prepare（force=true 补齐边界） ==')
    prepare_case('已完整发布 force=true → 拒绝（请递增 patch）', 'true',
                 dict(dist=tag, has_tag=1, has_rel=1, core='full'), 1, None,
                 ('已完整发布', 'patch'))
    prepare_case('全新未发布版本 force=true → 拒绝', 'true',
                 dict(dist='v0.0.0', has_tag=0, has_rel=0, core='none'), 1, None,
                 ('尚未进入发布流程',))
    prepare_case('dist-only 半发布 force=true → release=true 放行', 'true',
                 dict(dist=tag, has_tag=0, has_rel=0, core='none'), 0, 'true')
    prepare_case('tag+Release 缺核心包 force=true → release=true 放行', 'true',
                 dict(dist=tag, has_tag=1, has_rel=1, core='partial'), 0, 'true')
    prepare_case('仅 tag 存在的半发布 force=true → release=true 放行', 'true',
                 dict(dist='v0.0.0', has_tag=1, has_rel=0, core='none'), 0, 'true')

    print('== prepare（force=true：HEAD 与已有 tag 恢复前置校验） ==')
    prepare_case('HEAD 不等于远端 main tip → force=true 拒绝', 'true',
                 dict(dist=tag, has_tag=0, has_rel=0, core='none',
                      MOCK_REMOTE_MAIN='f' * 40), 1, None,
                 ('不一致', '远端 main'))
    prepare_case('远端 main 查询异常 → 显式失败', 'true',
                 dict(dist=tag, has_tag=0, has_rel=0, core='none', MOCK_MAIN_ERR=1),
                 1, None, ('读取远端 main',))
    prepare_case('tag 不是 HEAD 祖先 → force=true 拒绝', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none', MOCK_NOT_ANCESTOR=1),
                 1, None, ('祖先', '已存在 tag 不可移动'))
    prepare_case('tag 的 state.js 版本不符 → force=true 拒绝', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none', MOCK_STATE_MODE='bad'),
                 1, None, ('APP_VERSION', '已存在 tag 不可移动', mock_head))
    prepare_case('tag 的 state.js 仅注释命中 → 拒绝（行首精确赋值）', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none', MOCK_STATE_MODE='comment'),
                 1, None, ('APP_VERSION', '已存在 tag 不可移动'))
    prepare_case('tag 的 Makefile 版本不符 → force=true 拒绝', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none', MOCK_MAKE_MODE='bad'),
                 1, None, ('PKG_VERSION', '已存在 tag 不可移动'))
    prepare_case('tag 的 Makefile 仅注释命中 → 拒绝（行首精确赋值）', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none', MOCK_MAKE_MODE='comment'),
                 1, None, ('PKG_VERSION', '已存在 tag 不可移动'))
    prepare_case('tag 的 install.sh 与 HEAD 不一致 → force=true 拒绝', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none', MOCK_INSTALL_DIFF=1),
                 1, None, ('install.sh', '已存在 tag 不可移动'))
    prepare_case('tag 的非 dist 源码树与 HEAD 不一致 → force=true 拒绝且不写 release=true', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none', MOCK_SRC_DIFF=1),
                 1, None, ('非 dist 源码树', '不可复现', '禁止补发', '已存在 tag 不可移动'))
    prepare_case('tag 的非 dist 源码树与 HEAD 一致 → 正常放行', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none'),
                 0, 'true', ('非 dist 源码树校验通过',))
    prepare_case('annotated tag 解引用服务错误 → 显式失败', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none',
                      MOCK_TAG_TYPE='tag', MOCK_TAG_REF_SHA=tag_obj, MOCK_TAG_SHA=tag_commit,
                      MOCK_TAG_OBJECT_ERR=1), 1, None,
                 ('annotated tag 对象', '已存在 tag 不可移动', tag_obj))
    prepare_case('annotated tag 解引用到合法 commit → release=true', 'true',
                 dict(dist=tag, has_tag=1, has_rel=0, core='none',
                      MOCK_TAG_TYPE='tag', MOCK_TAG_REF_SHA=tag_obj, MOCK_TAG_SHA=tag_commit),
                 0, 'true', ('tag %s 指向 %s' % (tag, tag_commit), '校验通过'))

    print('== prepare（gh 查询异常必须显式失败） ==')
    prepare_case('tag 查询异常不当作不存在', 'false',
                 dict(dist=tag, has_tag=1, tag_err=1), 1, None, ('查询 tag',))
    prepare_case('Release 查询异常不当作不存在', 'false',
                 dict(dist=tag, has_tag=1, has_rel=1, rel_err=1), 1, None, ('查询 Release',))

    print('== published_check（tag / Release / 核心包判定） ==')
    published_case('tag 不存在 → skip=false', 'false',
                   dict(dist=tag, has_tag=0), 0, 'false')
    published_case('tag+Release+核心包齐全 → skip=true', 'false',
                   dict(dist=tag, has_tag=1, has_rel=1, core='full'), 0, 'true')
    published_case('tag 存在但 Release 缺失 force=false → 拒绝', 'false',
                   dict(dist=tag, has_tag=1, has_rel=0, core='none'), 1, None,
                   ('半发布', 'force=true'))
    published_case('tag 存在但 Release 缺失 force=true → skip=false 允许补齐', 'true',
                   dict(dist=tag, has_tag=1, has_rel=0, core='none'), 0, 'false')
    published_case('tag+Release 缺核心包 force=false → 拒绝', 'false',
                   dict(dist=tag, has_tag=1, has_rel=1, core='partial'), 1, None,
                   ('半发布', 'force=true'))
    published_case('tag+Release 缺核心包 force=true → skip=false 允许补齐', 'true',
                   dict(dist=tag, has_tag=1, has_rel=1, core='partial'), 0, 'false')
    published_case('tag 查询异常 → 显式失败', 'false',
                   dict(dist=tag, has_tag=1, tag_err=1), 1, None, ('查询 tag',))
    published_case('Release 查询异常 → 显式失败', 'false',
                   dict(dist=tag, has_tag=1, rel_err=1), 1, None, ('查询 Release',))

    shutil.rmtree(td, ignore_errors=True)
    bad = [label for label, ok in results if not ok]
    if bad:
        print('\n✘ 发布状态机回归失败 %d 项：' % len(bad))
        for label in bad:
            print('  · ' + label)
        return 1
    print('\n✔ 发布状态机回归通过（%d 项）' % len(results))
    return 0


if __name__ == '__main__':
    sys.exit(main())
