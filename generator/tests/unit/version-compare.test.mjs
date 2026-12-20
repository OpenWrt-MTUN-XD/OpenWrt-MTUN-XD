import { describe, expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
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
