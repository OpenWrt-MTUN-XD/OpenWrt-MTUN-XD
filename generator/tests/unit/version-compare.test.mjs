import { describe, expect, test } from 'bun:test';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// upgrade.js 是 LuCI 视图模块（依赖 view/baseclass），不能直接 import。
// 这里从源码中抽取版本比较这一组纯函数，在 bun 里真实执行，覆盖 SemVer / 旧日期 / -rN / metadata 边界。
const ROOT = join(dirname(fileURLToPath(import.meta.url)), '../../..');
const SRC = readFileSync(join(ROOT, 'package/www/luci-static/resources/view/mtun-xd/upgrade.js'), 'utf8');
const START = SRC.indexOf('\t\tvar verParts = function');
const END = SRC.indexOf('\t\tvar jobs = Object.keys(urls)', START);
if (START < 0 || END < 0) throw new Error('upgrade.js 里找不到版本比较函数块（verParts … newer）');

const factory = new Function(
  SRC.slice(START, END) + '\nreturn { verParts, normalizeVer, isLegacyDate, cmpVer, newer };',
);
const { verParts, normalizeVer, isLegacyDate, cmpVer, newer } = factory();

// generator.sh 是纯 POSIX shell；ver_gt 与 self_upgrade_suite 用真实 sh 执行。
const GIT_SH = 'C:/Program Files/Git/usr/bin/sh.exe';
const SH = existsSync(GIT_SH) ? GIT_SH : 'sh';
const SH_ENV = {
  ...process.env,
  PATH: (existsSync(GIT_SH) ? dirname(GIT_SH) + delimiter : '') + (process.env.PATH || ''),
};
const GEN_SRC = readFileSync(join(ROOT, 'generator/deploy/generator.sh'), 'utf8');

function extractShellFn(name) {
  const m = GEN_SRC.match(new RegExp('^' + name + '\\(\\)\\s*\\{[\\s\\S]*?^\\}', 'm'));
  if (!m) throw new Error(`generator.sh 里找不到函数 ${name}`);
  return m[0];
}

const VER_GT_FN = extractShellFn('ver_gt');
const SELF_UPGRADE_FN = extractShellFn('self_upgrade_suite');

function runSh(script, args = [], extraEnv = {}) {
  const r = spawnSync(SH, ['-c', script, 'mtun-xd-version-test', ...args], {
    env: { ...SH_ENV, ...extraEnv },
    encoding: 'utf8',
  });
  if (r.error) throw r.error;
  return r;
}

function verGtCodes(cases) {
  const rows = cases.map(([a, b]) => `${a} ${b}`).join('\n');
  const script = VER_GT_FN + '\nwhile read -r a b; do ver_gt "$a" "$b"; printf "%s\\n" "$?"; done <<\'EOF\'\n'
    + rows + '\nEOF\n';
  const r = runSh(script);
  if (r.status !== 0 || r.stderr) throw new Error(`ver_gt 批处理失败：${r.stderr || r.status}`);
  return r.stdout.trim().split('\n').map((x) => x === '0');
}

describe('upgrade.js 版本比较（从视图抽取的纯函数）', () => {
  test('build metadata 与 -rN 不参与比较', () => {
    expect(cmpVer('1.0.0+exp.sha-123', '1.0.0')).toBe(0);
    expect(cmpVer('1.0.0-r1', '1.0.0')).toBe(0);
    expect(verParts('1.0.0+exp.sha-123')).toEqual({ core: [1, 0, 0], pre: null });
    expect(verParts('1.0.0-r1')).toEqual({ core: [1, 0, 0], pre: null });
  });

  test('旧日期 -rN 可识别并归一', () => {
    expect(isLegacyDate('2027.01.28-r1')).toBe(true);
    expect(isLegacyDate('v2027.01.28-r1')).toBe(true);
    expect(normalizeVer('v2027.01.28-r1')).toBe('2027.01.28');
    expect(normalizeVer('1.0.0-beta.1-r2')).toBe('1.0.0-beta.1');
  });

  test('旧日期（含 -rN）早于 SemVer；旧日期之间按日期排序', () => {
    expect(newer('1.0.0', '2027.01.28-r1')).toBe(true);
    expect(newer('1.0.0', '2027.01.28')).toBe(true);
    expect(newer('2027.01.28', '1.0.0')).toBe(false);
    expect(newer('2027.01.28', '2027.01.27')).toBe(true);
    expect(newer('2027.01.27', '2027.01.28')).toBe(false);
    expect(newer('1.0.0-alpha.1', '2027.01.28')).toBe(true);
    expect(newer('2027.01.28', '1.0.0-alpha.1')).toBe(false);
  });

  test('SemVer 预发布顺序：alpha < beta < rc < 正式版', () => {
    expect(newer('1.1.0-beta.1', '1.1.0-alpha.2')).toBe(true);
    expect(newer('1.0.0-beta.1', '1.0.0-alpha.10')).toBe(true);
    expect(newer('1.0.0-alpha.10', '1.0.0-alpha.2')).toBe(true);
    expect(newer('1.0.0-alpha.2', '1.0.0-alpha.10')).toBe(false);
    expect(newer('1.0.0-rc.1', '1.0.0-beta.1')).toBe(true);
    expect(newer('1.0.0', '1.0.0-rc.1')).toBe(true);
    expect(newer('1.0.0-rc.1', '1.0.0')).toBe(false);
  });

  test('1.0.0 与 1.0.0-r1 等价；build metadata 里的 - 不误判为预发布', () => {
    expect(newer('1.0.0', '1.0.0-r1')).toBe(false);
    expect(newer('1.0.0-r1', '1.0.0')).toBe(false);
    expect(verParts('1.0.0+exp.sha-123')).toEqual({ core: [1, 0, 0], pre: null });
    expect(verParts('1.1.0-beta.1+exp.sha-123')).toEqual({ core: [1, 1, 0], pre: ['beta', '1'] });
  });
});

describe('generator.sh ver_gt 与 self_upgrade_suite', () => {
  test('ver_gt：SemVer 预发布、旧日期与 -rN/metadata 边界', () => {
    const cases = [
      ['1.0.0', '1.0.0-beta.1', true],
      ['1.0.0-beta.1', '1.0.0', false],
      ['1.0.0-beta.1', '1.0.0-alpha.1', true],
      ['1.0.0', '2027.01.28', true],
      ['2027.01.28', '1.0.0', false],
      ['2027.01.28', '2027.01.27', true],
      ['1.0.0-alpha.10', '1.0.0-alpha.2', true],
      ['1.0.0-alpha.2', '1.0.0-alpha.10', false],
      ['1.0.0-rc.1', '1.0.0-beta.1', true],
      ['1.0.0', '1.0.0-r1', false],
      ['1.0.0+exp.sha-123', '1.0.0', false],
      ['2027.01.28-r1', '2027.01.27', true],
      ['v1.0.1', 'v1.0.0', true],
      ['1.0.0', '1.0.0', false],
      ['2027.01.27', '1.0.0-alpha.1', false],
    ];
    const got = verGtCodes(cases);
    for (let i = 0; i < cases.length; i++) {
      expect(got[i], `ver_gt ${cases[i][0]} ${cases[i][1]}`).toBe(cases[i][2]);
    }
  }, 30000);

  test('旧 dist kit v2027.01.28 在已装 v1.0.0 时不触发 self_upgrade_suite 升级或降级', () => {
    const dir = mkdtempSync(join(tmpdir(), 'mtun-selfup-'));
    try {
      const kit = join(dir, 'kit');
      mkdirSync(kit);
      const state = join(kit, 'state.js');
      const mock = join(dir, 'mock-mtun-xd');
      const log = join(dir, 'console.log');
      writeFileSync(mock, [
        '#!/bin/sh',
        '# console) upgrade_console — 让 self_upgrade_suite 的 grep 认出新套件分支',
        'if [ "$1" = "version" ]; then printf "%s\\n" "${MOCK_CUR:-1.0.0}"; exit 0; fi',
        'if [ "$1" = "console" ]; then printf "console\\n" >> "$MOCK_LOG"; exit 0; fi',
        'exit 0',
        '',
      ].join('\n'));
      chmodSync(mock, 0o755);
      const script = [
        VER_GT_FN,
        SELF_UPGRADE_FN.split('/usr/sbin/mtun-xd').join(mock.replaceAll('\\', '/')),
        'G="$1"; SI=""; BRIDGED=0',
        'self_upgrade_suite',
        'printf "BRIDGED=%s\\n" "$BRIDGED"',
      ].join('\n');
      const env = { MOCK_LOG: log };

      // 旧 dist kit（APP_VERSION v2027.01.28）+ 已安装 v1.0.0：kit 更旧，不得升级或降级
      writeFileSync(state, "var APP_VERSION = 'v2027.01.28';\n");
      let r = runSh(script, [kit], { ...env, MOCK_CUR: '1.0.0' });
      expect(r.status, r.stderr).toBe(0);
      expect(r.stdout).toContain('BRIDGED=0');
      expect(r.stdout).not.toContain('升级到');
      expect(existsSync(log)).toBe(false);

      // 正向对照：新 kit v1.0.0 + 已安装旧日期版本，仍能识别为升级
      writeFileSync(state, "var APP_VERSION = 'v1.0.0';\n");
      r = runSh(script, [kit], { ...env, MOCK_CUR: '2027.01.28' });
      expect(r.status, r.stderr).toBe(0);
      expect(r.stdout).toContain('升级到 1.0.0');
      expect(r.stdout).toContain('BRIDGED=1');
      expect(existsSync(log)).toBe(true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
