import { describe, expect, test } from 'bun:test';
import { loadCore } from '../helpers/load.mjs';

const MH = loadCore();

function resetWith(node) {
  const s = MH.ui.state;
  Object.assign(s, MH.defaultState(), { adBlock: false });
  s.nodes = [node];
  s.secret = '123456';
  s.port = 9090;
  return s;
}

function genWith(node) {
  resetWith(node);
  return MH.ui.buildConfig();
}

const gen = () => MH.ui.buildConfig();
const line = (k, v) => new RegExp(k + ': "?' + String(v).replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '"?\n');
const ssr = (extra) => Object.assign(
  { type: 'ssr', name: 'R1', server: '1.2.3.4', port: 8388, cipher: 'aes-256-cfb', password: 'pw' }, extra);

const CIPHERS = ['aes-128-cfb', 'aes-192-cfb', 'aes-256-cfb', 'aes-128-ctr', 'aes-192-ctr',
  'aes-256-ctr', 'rc4-md5', 'chacha20', 'chacha20-ietf', 'xchacha20', 'none', 'dummy'];
const OBFS = ['plain', 'http_simple', 'http_post', 'random_head', 'tls1.2_ticket_auth',
  'tls1.2_ticket_fastauth'];
const PROTOS = ['origin', 'auth_sha1_v4', 'auth_aes128_md5', 'auth_aes128_sha1',
  'auth_chain_a', 'auth_chain_b'];

/**
 * ssr 的 cipher / obfs / protocol 是独立于 ss 的三套名单，证据是 mihomo v1.19.35 的 `-t`：
 * 名单外的值一律 `cipher ... initialize error` / `Obfs xxx not supported`，
 * 拒绝的是**整份**配置，所以生成前就停。
 */
describe('ssr：cipher 名单', () => {
  for (const c of CIPHERS) {
    test('放行 ' + c, () => expect(genWith(ssr({ cipher: c }))).toMatch(line('cipher', c)));
  }

  test('AES-256-CFB 归一为小写', () => {
    const y = genWith(ssr({ cipher: 'AES-256-CFB' }));
    expect(y).toMatch(line('cipher', 'aes-256-cfb'));
    expect(y).not.toContain('AES-256-CFB');
  });

  test('空 cipher 兜底 aes-256-cfb', () => {
    expect(genWith(ssr({ cipher: '' }))).toMatch(line('cipher', 'aes-256-cfb'));
  });

  test('缺 cipher 兜底 aes-256-cfb', () => {
    const n = ssr({});
    delete n.cipher;
    expect(genWith(n)).toMatch(line('cipher', 'aes-256-cfb'));
  });

  test('aes-256-gcm 被拦（ss 能用，ssr 不能）', () => {
    resetWith(ssr({ cipher: 'aes-256-gcm' }));
    expect(gen).toThrow(/ssr 加密方式不受内核支持/);
  });

  test('2022-blake3 被拦', () => {
    resetWith(ssr({ cipher: '2022-blake3-aes-256-gcm' }));
    expect(gen).toThrow(/ssr 加密方式不受内核支持/);
  });

  test('乱填被拦', () => {
    resetWith(ssr({ cipher: 'foo-bar' }));
    expect(gen).toThrow(/ssr 加密方式不受内核支持/);
  });
});

describe('ssr：obfs 名单', () => {
  for (const o of OBFS) {
    test('放行 ' + o, () => expect(genWith(ssr({ obfs: o }))).toMatch(line('obfs', o)));
  }

  test('PLAIN 归一为小写', () => {
    const y = genWith(ssr({ obfs: 'PLAIN' }));
    expect(y).toMatch(line('obfs', 'plain'));
    expect(y).not.toContain('PLAIN');
  });

  test('不写 obfs 走 plain', () => {
    expect(genWith(ssr({}))).toMatch(line('obfs', 'plain'));
  });

  test('名单外被拦', () => {
    resetWith(ssr({ obfs: 'foo' }));
    expect(gen).toThrow(/ssr 的 obfs 不受内核支持/);
  });
});

describe('ssr：protocol 名单', () => {
  for (const p of PROTOS) {
    test('放行 ' + p, () => expect(genWith(ssr({ protocol: p }))).toMatch(line('protocol', p)));
  }

  test('ORIGIN 归一为小写', () => {
    const y = genWith(ssr({ protocol: 'ORIGIN' }));
    expect(y).toMatch(line('protocol', 'origin'));
    expect(y).not.toContain('ORIGIN');
  });

  test('不写 protocol 走 origin', () => {
    expect(genWith(ssr({}))).toMatch(line('protocol', 'origin'));
  });

  test('auth_chain_c 被拦（内核只到 b）', () => {
    resetWith(ssr({ protocol: 'auth_chain_c' }));
    expect(gen).toThrow(/ssr 的 protocol 不受内核支持/);
  });
});

describe('dummy 的归属：只有 ssr 认', () => {
  test('ssr dummy 放行', () => {
    expect(genWith(ssr({ cipher: 'dummy' }))).toMatch(line('cipher', 'dummy'));
  });

  test('ss 的 dummy 被拦', () => {
    resetWith({ type: 'ss', name: 'S1', server: '1.2.3.4', port: 8388, method: 'dummy', password: 'pw' });
    expect(gen).toThrow(/ss 加密方式不受内核支持/);
  });
});
