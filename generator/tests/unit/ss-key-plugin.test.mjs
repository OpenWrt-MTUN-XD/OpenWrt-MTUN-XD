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

const K16 = 'AAAAAAAAAAAAAAAAAAAAAA==';
const K32 = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
const ss = (extra) => Object.assign(
  { type: 'ss', name: 'S1', server: '1.2.3.4', port: 8388, method: 'aes-256-gcm', password: 'pw' }, extra);

/**
 * 2022-blake3 的 password 是 base64 密钥，证据是 mihomo v1.19.35 的 `-t`：
 *   `bad key length, required 16/32` / `decode key: illegal base64 data`，
 * 与普通密码不同 —— 长度错了整份配置拒载，所以生成前按 cipher 核对解出的字节数。
 */
describe('ss：2022-blake3 的密钥长度', () => {
  test('aes-128-gcm + 16 字节密钥放行', () => {
    expect(genWith(ss({ method: '2022-blake3-aes-128-gcm', password: K16 }))).toMatch(line('cipher', '2022-blake3-aes-128-gcm'));
  });

  test('aes-128-gcm + 32 字节密钥被拦', () => {
    resetWith(ss({ method: '2022-blake3-aes-128-gcm', password: K32 }));
    expect(gen).toThrow(/需为 16 字节的 base64/);
  });

  test('aes-256-gcm + 32 字节密钥放行', () => {
    expect(genWith(ss({ method: '2022-blake3-aes-256-gcm', password: K32 }))).toMatch(line('cipher', '2022-blake3-aes-256-gcm'));
  });

  test('aes-256-gcm + 16 字节密钥被拦', () => {
    resetWith(ss({ method: '2022-blake3-aes-256-gcm', password: K16 }));
    expect(gen).toThrow(/需为 32 字节的 base64/);
  });

  test('chacha20-poly1305 + 32 字节密钥放行', () => {
    expect(genWith(ss({ method: '2022-blake3-chacha20-poly1305', password: K32 }))).toMatch(line('cipher', '2022-blake3-chacha20-poly1305'));
  });

  test('普通密码被拦', () => {
    resetWith(ss({ method: '2022-blake3-aes-256-gcm', password: 'testpass' }));
    expect(gen).toThrow(/2022-blake3 密码/);
  });

  test('去掉 padding 的密钥被拦', () => {
    resetWith(ss({ method: '2022-blake3-aes-128-gcm', password: 'AAAAAAAAAAAAAAAAAAAAAA' }));
    expect(gen).toThrow(/格式不合法/);
  });

  test('多用户 key:key 放行', () => {
    expect(genWith(ss({ method: '2022-blake3-aes-128-gcm', password: K16 + ':' + K16 }))).toMatch(line('password', K16 + ':' + K16));
  });
});

/**
 * ss 插件的必填项，证据同样是 `-t`：
 *   obfs / v2ray-plugin：`obfs mode error: xxx`（mode 大小写敏感）
 *   shadow-tls：缺 host / password / version → `unset fields`
 *   restls：缺 version-hint → `unset fields`
 */
describe('ss：插件必填项', () => {
  test('obfs + tls 放行', () => {
    const y = genWith(ss({ plugin: 'obfs', plugin_opts: { mode: 'tls', host: 'bing.com' } }));
    expect(y).toMatch(line('plugin', 'obfs'));
    expect(y).toMatch(line('mode', 'tls'));
  });

  test('obfs-local 别名归一到 obfs', () => {
    const y = genWith(ss({ plugin: 'obfs-local', plugin_opts: { obfs: 'http', 'obfs-host': 'bing.com' } }));
    expect(y).toMatch(line('plugin', 'obfs'));
    expect(y).toMatch(line('mode', 'http'));
    expect(y).not.toContain('obfs-local');
  });

  test('mode 大写归一为小写', () => {
    const y = genWith(ss({ plugin: 'obfs', plugin_opts: { mode: 'TLS', host: 'bing.com' } }));
    expect(y).toMatch(line('mode', 'tls'));
  });

  test('obfs 缺 mode 被拦', () => {
    resetWith(ss({ plugin: 'obfs', plugin_opts: { host: 'bing.com' } }));
    expect(gen).toThrow(/obfs 模式只支持 http \/ tls/);
  });

  test('obfs 模式乱填被拦', () => {
    resetWith(ss({ plugin: 'obfs', plugin_opts: { mode: 'foo', host: 'bing.com' } }));
    expect(gen).toThrow(/obfs 模式只支持 http \/ tls/);
  });

  test('v2ray-plugin + websocket 放行', () => {
    expect(genWith(ss({ plugin: 'v2ray-plugin', plugin_opts: { mode: 'websocket', host: 'bing.com', path: '/x' } })))
      .toMatch(line('mode', 'websocket'));
  });

  test('v2ray-plugin 缺 mode 被拦', () => {
    resetWith(ss({ plugin: 'v2ray-plugin', plugin_opts: { host: 'bing.com' } }));
    expect(gen).toThrow(/v2ray-plugin 模式只支持 websocket/);
  });

  test('v2ray-plugin quic 被拦（内核只有 websocket）', () => {
    resetWith(ss({ plugin: 'v2ray-plugin', plugin_opts: { mode: 'quic', host: 'bing.com' } }));
    expect(gen).toThrow(/v2ray-plugin 模式只支持 websocket/);
  });

  test('shadow-tls 三件套齐全放行', () => {
    expect(genWith(ss({ plugin: 'shadow-tls', plugin_opts: { host: 'bing.com', password: 'abc', version: 3 } })))
      .toMatch(line('plugin', 'shadow-tls'));
  });

  test('shadow-tls 缺 host 被拦', () => {
    resetWith(ss({ plugin: 'shadow-tls', plugin_opts: { password: 'abc', version: 3 } }));
    expect(gen).toThrow(/shadow-tls 缺少必填项：host/);
  });

  test('restls 齐全放行', () => {
    expect(genWith(ss({ plugin: 'restls', plugin_opts: { host: 'bing.com', password: 'abc', 'version-hint': 'tls13' } })))
      .toMatch(line('plugin', 'restls'));
  });

  test('restls 缺 version-hint 被拦', () => {
    resetWith(ss({ plugin: 'restls', plugin_opts: { host: 'bing.com', password: 'abc' } }));
    expect(gen).toThrow(/restls 缺少必填项：version-hint/);
  });

  test('未知插件不拦（内核静默忽略）', () => {
    const y = genWith(ss({ plugin: 'foo-plugin', plugin_opts: { mode: 'x' } }));
    expect(y).toMatch(line('plugin', 'foo-plugin'));
  });
});
