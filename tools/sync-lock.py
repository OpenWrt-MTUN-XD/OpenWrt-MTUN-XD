#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 deploy/lib/mtun-lock.sh 同步注入 install.sh / mtun-xd 的标记块。

用法：
    python3 tools/sync-lock.py            # 写入两份脚本
    python3 tools/sync-lock.py --check    # 只检查是否漂移，漂移返回 1

锁路径仍由各脚本自己定义；共享的是实现，不是锁实例。
"""
import argparse
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LIB = ROOT / 'deploy' / 'lib' / 'mtun-lock.sh'
TARGETS = [
    ROOT / 'install.sh',
    ROOT / 'package' / 'usr' / 'sbin' / 'mtun-xd',
]
BEGIN = '# >>> MTUN-LOCK-BEGIN'
END = '# <<< MTUN-LOCK-END'


def block_text():
    body = LIB.read_text(encoding='utf-8').rstrip('\n')
    return f'{BEGIN} (generated from deploy/lib/mtun-lock.sh; do not edit)\n{body}\n{END}'


def replace_block(path, new_block):
    src = path.read_text(encoding='utf-8')
    i = src.find(BEGIN)
    j = src.find(END)
    if i < 0 or j < 0 or j < i:
        raise SystemExit(f'{path}: 缺少 MTUN-LOCK 标记块')
    j += len(END)
    old = src[i:j]
    return src[:i] + new_block + src[j:], old


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    new = block_text()
    drift = []
    for path in TARGETS:
        updated, old = replace_block(path, new)
        if old != new:
            drift.append(str(path.relative_to(ROOT)))
            if not args.check:
                path.write_text(updated, encoding='utf-8', newline='\n')
    if args.check:
        if drift:
            print('锁实现漂移：' + ', '.join(drift))
            print('请运行：python3 tools/sync-lock.py')
            return 1
        print('锁实现同步：OK')
        return 0
    print('已同步：' + (', '.join(drift) if drift else '无变化'))
    return 0


if __name__ == '__main__':
    sys.exit(main())
