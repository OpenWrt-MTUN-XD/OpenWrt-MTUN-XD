import { describe, expect, test } from 'bun:test';
import { readFileSync } from 'fs';

/*
 * index.html 的结构体检。
 *
 * 勾选框 `<label class="check">` 改 `<div>` 时，带 `id=` 的行只换了开标签、`</label>` 忘了换的话
 * 浏览器会把后面的卡片全塞进那个 div 里，「设置」整页挤成一条窄列、卡片互相重叠。单元测试跑不到
 * DOM，所以这里用最朴素的标签配平来兜底：数量对不上、或某个 .check 行里出现 `</label>`，直接红。
 */
const html = readFileSync(new URL('../../index.html', import.meta.url), 'utf8');
const count = (re) => (html.match(re) || []).length;

describe('index.html 结构', () => {
  test('div / label 标签配平', () => {
    expect(count(/<div\b/g)).toBe(count(/<\/div>/g));
    expect(count(/<label\b/g)).toBe(count(/<\/label>/g));
  });

  test('勾选框标签配平（label.check 允许，但不能忘了闭合）', () => {
    const labelRows = html.split('\n').filter((ln) => ln.includes('<label class="check"'));
    expect(labelRows.length).toBeGreaterThan(0);
    expect(labelRows.every((ln) => ln.includes('</label>'))).toBe(true);
    expect(count(/<label\b/g)).toBe(count(/<\/label>/g));
  });

  test('UDP 转 TCP 位于基础设置，保活间隔控件已移除', () => {
    const basic = html.slice(html.indexOf('id="basic-panel"'), html.indexOf('id="adv-panel"'));
    const adv = html.slice(html.indexOf('id="adv-panel"'));
    expect(basic).toContain('id="ss-uot"');
    expect(basic).toContain('for="ss-uot">UDP 转 TCP</label>');
    expect(basic).toContain('将 Shadowsocks 节点的 UDP 流量封装进 TCP 传输，需服务端支持 UOT');
    expect(adv).not.toContain('id="ss-uot"');
    expect(html).not.toContain('id="keep-alive-interval"');
  });

  test('界面说明文案统一不使用句号', () => {
    const noteRe = /<([a-z0-9]+)\b[^>]*\bclass="(?:[^"]*\s)?(?:hint|card-desc|preview-empty)(?:\s[^"]*)?"[^>]*>([\s\S]*?)<\/\1>/g;
    const noteTexts = [...html.matchAll(noteRe)]
      .map((m) => m[2].replace(/<[^>]+>/g, '').trim())
      .filter(Boolean);
    expect(noteTexts.length).toBeGreaterThanOrEqual(30);
    expect(noteTexts.filter((t) => t.includes('。'))).toEqual([]);
  });

  test('页面元信息、动态提示与确认框统一不使用句号', () => {
    const stripComments = (src) => src
      .replace(/<!--[\s\S]*?-->/g, '')
      .replace(/\/\*[\s\S]*?\*\//g, '')
      .split('\n')
      .map((ln) => ln.replace(/(^|[^:])\/\/.*$/, '$1'))
      .filter((ln) => !/^\s*\*/.test(ln))
      .join('\n');
    const files = [
      '../../index.html',
      '../../app/apply.js',
      '../../app/embed.js',
      '../../app/gate.js',
      '../../app/main.js',
      '../../app/secret.js',
      '../../app/state.js',
      '../../app/subscription.js',
      '../../app/theme-hint.js',
      '../../app/ui.js',
      '../../app/core/engines.js',
      '../../app/core/parsers.js',
      '../../app/core/render.js',
      '../../app/core/util.js',
      '../../app/core/yaml-load.js',
      '../../app/core/yaml.js',
      '../../deploy/btn.js',
    ];
    const hits = files.filter((rel) => {
      const src = readFileSync(new URL(rel, import.meta.url), 'utf8');
      return stripComments(src).includes('。');
    });
    expect(hits).toEqual([]);
  });
});
