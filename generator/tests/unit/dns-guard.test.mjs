import { describe, expect, test } from 'bun:test';
import { loadCore, loadFixtures } from '../helpers/load.mjs';

const MH = loadCore();
const fx = loadFixtures();

/**
 * 生成前的形态校验 —— 这几类输入写出去内核会**拒绝整份配置**（不是只坏一个节点），
 * 证据是 mihomo v1.19.35 的 `-t`：
 *   - `unsupport scheme: h3` / `unsupport scheme: foo`
 *   - `default nameserver should be pure IP`
 * 所以必须在 buildConfig 阶段就拦下来，报错并定位到那一格。
 */
function reset(overrides = {}) {
  const s = MH.ui.state;
  Object.assign(s, MH.defaultState(), { adBlock: false });
  s.nodes = MH.parseAnyInput(fx.nodes_text);
  s.secret = '123456';
  s.port = 9090;
  Object.assign(s, overrides);
  return s;
}

const gen = () => MH.ui.buildConfig();

describe('DNS：协议白名单（内核 -t 实测能过的 8 种）', () => {
  for (const addr of [
    'udp://8.8.8.8',
    'tcp://8.8.8.8',
    'tls://8.8.8.8',
    'https://dns.alidns.com/dns-query',
    'quic://dns.adguard.com',
    'dhcp://en0',
    'system://',
    'rcode://refused',
    '8.8.8.8',
    '8.8.8.8:5353',
    'https://1.1.1.1/dns-query#h3=true',
  ]) {
    test('放行 ' + addr, () => {
      reset({ dnsNameserver: [addr] });
      expect(gen()).toContain(addr);
    });
  }

  test('h3:// 被拦，并指向 DoH3 的正确写法', () => {
    reset({ dnsNameserver: ['h3://dns.google/dns-query'] });
    expect(gen).toThrow(/h3/);
    expect(gen).toThrow(/#h3=true/);
  });

  test('未知协议被拦，报错里带可用协议', () => {
    reset({ dnsNameserver: ['foo://bar.com'] });
    expect(gen).toThrow(/协议不支持/);
    expect(gen).toThrow(/https/);
  });

  test('其余各组同样校验（节点 / 直连 / 中国 / 国外）', () => {
    reset({ dnsProxyServerNs: ['h3://a.com'] });
    expect(gen).toThrow(/h3/);
    reset({ dnsDirectNs: ['foo://a.com'] });
    expect(gen).toThrow(/协议不支持/);
    reset({ dnsPolicyCn: ['h3://a.com'] });
    expect(gen).toThrow(/h3/);
    reset({ dnsPolicyGeo: ['h3://a.com'] });
    expect(gen).toThrow(/h3/);
  });
});

describe('DNS：引导 DNS 必须纯 IP（内核 default nameserver should be pure IP）', () => {
  for (const addr of ['223.5.5.5', '8.8.8.8:53', '[2400:3200::1]', '2400:3200::1', 'tls://8.8.4.4', 'https://1.1.1.1/dns-query']) {
    test('放行 ' + addr, () => {
      reset({ dnsDefaultNs: [addr] });
      expect(gen()).toContain('default-nameserver:');
    });
  }

  test('写域名被拦', () => {
    reset({ dnsDefaultNs: ['dns.alidns.com'] });
    expect(gen).toThrow(/引导 DNS 必须是纯 IP/);
  });

  test('写加密 DNS 但主机是域名也被拦', () => {
    reset({ dnsDefaultNs: ['https://dns.google/dns-query'] });
    expect(gen).toThrow(/引导 DNS 必须是纯 IP/);
  });

  test('用 system 当引导 DNS 被拦（解析死循环）', () => {
    reset({ dnsDefaultNs: ['system'] });
    expect(gen).toThrow(/引导 DNS 必须是纯 IP/);
  });
});

describe('劫持 DNS 形态（内核不报错、直接忽略，写错等于静默失效）', () => {
  for (const addr of ['any:53', 'tcp://any:53', '[::1]:53', '0.0.0.0:53']) {
    test('放行 ' + addr, () => {
      reset({ dnsHijack: [addr] });
      expect(gen()).toContain(addr);
    });
  }

  for (const bad of ['bad', 'any', 'any:99999', 'foo://any:53']) {
    test('拦下 ' + bad, () => {
      reset({ dnsHijack: [bad] });
      expect(gen).toThrow(/劫持 DNS/);
    });
  }
});

describe('节点名：生成前断言（导入侧已清洗，这里是最后一道）', () => {
  test('含 ": " 的名字被拦（YAML 会变成 map）', () => {
    reset();
    MH.ui.state.nodes[0].name = 'US: 1x';
    expect(gen).toThrow(/节点名含非法字符/);
  });

  test('含 " #" 的名字被拦（YAML 会当注释截断）', () => {
    reset();
    MH.ui.state.nodes[0].name = 'HK #1';
    expect(gen).toThrow(/节点名含非法字符/);
  });

  test('与内核保留名冲突被拦', () => {
    reset();
    MH.ui.state.nodes[0].name = 'DIRECT';
    expect(gen).toThrow(/保留名/);
  });

  test('正常名字（中文 / emoji / 全角括号）不受影响', () => {
    reset();
    MH.ui.state.nodes[0].name = '🇭🇰 香港「01」';
    expect(gen()).toContain('🇭🇰 香港「01」');
  });
});
