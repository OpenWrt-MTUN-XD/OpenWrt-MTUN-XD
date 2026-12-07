import { describe, expect, test } from 'bun:test';
import { loadCore } from '../helpers/load.mjs';

const MH = loadCore();
const ui = MH.ui;

/**
 * 「自定义规则出口」的两处缺陷：
 *   ① 待添加的出口被按「菜单里能不能选」过滤 → 变成默认出口/进了智能组就被重置成 DIRECT
 *   ② 打开自动优选时，反选全丢的多节点规则被整条删掉（用户丢数据，且没有任何提示）
 */
describe('自定义规则出口', () => {
  test('validRuleActions：节点还在就保留，不因为"菜单里不列它"变成 DIRECT', () => {
    // 按 ruleOptions（会剔掉默认出口 / 智能组成员）过滤 ⇒ 这里会得到 ['DIRECT']
    expect(ui.validRuleActions(['B'], ['A', 'B', 'C'])).toEqual(['B']);
    expect(ui.validRuleActions(['B', 'C'], ['A', 'B', 'C'])).toEqual(['B', 'C']);
  });

  test('validRuleActions：节点被删掉才剔除；一个都不剩才回落 DIRECT', () => {
    expect(ui.validRuleActions(['B', 'C'], ['A'])).toEqual(['DIRECT']);
    expect(ui.validRuleActions(['B'], ['A'])).toEqual(['DIRECT']);
    expect(ui.validRuleActions([], ['A'])).toEqual(['DIRECT']);
    expect(ui.validRuleActions(['DIRECT', 'B'], ['B'])).toEqual(['DIRECT']);
  });

  test('narrowRuleActions：反选全丢时降级成单选，不删规则', () => {
    expect(ui.narrowRuleActions(['A', 'B'], [])).toEqual(['A']);
    expect(ui.narrowRuleActions(['A', 'B'], ['B'])).toEqual(['B']);
    expect(ui.narrowRuleActions(['A'], [])).toEqual(['A']);
    expect(ui.narrowRuleActions(['DIRECT'], ['A'])).toEqual(['DIRECT']);
  });
});

describe('IPv6 规则目标拦截', () => {
  test('内网控制：IPv6 目标被拦截', () => {
    expect(ui.v6TargetBlocked('oneip', false, 'fd00::/64')).toBe('oneip');
  });

  test('精准分流关闭 IPv6：IPv6 目标被拦截', () => {
    expect(ui.v6TargetBlocked('split', false, 'fd00::/64')).toBe('ipv6-off');
  });

  test('精准分流开启 IPv6：IPv6 目标放行', () => {
    expect(ui.v6TargetBlocked('split', true, 'fd00::/64')).toBe('');
  });

  test('IPv4 / 域名 / 空目标不拦截', () => {
    expect(ui.v6TargetBlocked('split', false, '192.168.1.0/24')).toBe('');
    expect(ui.v6TargetBlocked('split', false, 'example.com')).toBe('');
    expect(ui.v6TargetBlocked('split', false, '')).toBe('');
  });
});

describe('域名后缀目标', () => {
  test('suffixTarget：*. 与 . 等价，去除前缀', () => {
    expect(MH.suffixTarget('*.a.com')).toBe('a.com');
    expect(MH.suffixTarget('.a.com')).toBe('a.com');
  });

  test('suffixTarget：裸域名 / IP / 空值不识别', () => {
    expect(MH.suffixTarget('a.com')).toBe('');
    expect(MH.suffixTarget('1.2.3.4')).toBe('');
    expect(MH.suffixTarget('')).toBe('');
  });

  test('suffixTarget：拒绝非最左通配符与残缺写法', () => {
    expect(MH.suffixTarget('*.a.*.com')).toBe('');
    expect(MH.suffixTarget('*')).toBe('');
    expect(MH.suffixTarget('*.')).toBe('');
    expect(MH.suffixTarget('a.*.com')).toBe('');
    expect(MH.suffixTarget('example.*')).toBe('');
  });

  test('ruleEntryForTarget：两种写法归一为同一条后缀规则', () => {
    const a = ui.ruleEntryForTarget('*.a.com', ['N']);
    const b = ui.ruleEntryForTarget('.a.com', ['N']);
    expect(a).toEqual({ target: 'a.com', type: 'domain-suffix', actions: ['N'] });
    expect(b).toEqual(a);
  });
});
