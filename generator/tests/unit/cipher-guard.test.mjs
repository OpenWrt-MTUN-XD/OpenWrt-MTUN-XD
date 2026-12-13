import { describe, expect, test } from 'bun:test';
import { loadCore, loadFixtures } from '../helpers/load.mjs';

const MH = loadCore();
const fx = loadFixtures();

/**
 * 加密方式与 Snell v6 psk 的生成前断言 —— 证据是 mihomo v1.19.34 / v1.19.35 的 `-t`：
 *   - ss：cipher 名单外 → unknown method；且大小写敏感，AES-256-GCM 同样拒
 *   - vmess：cipher 名单外 → unsupported security type
 *   - snell v6：psk length must be between 12 and 255 bytes（v4/v5 无此限）
 * 三者都会让内核拒绝整份配置，所以必须在 buildConfig 阶段拦下来。
 */
function genWith(node) {
  const s = MH.ui.state;
  Object.assign(s, MH.defaultState(), { adBlock: false });
  s.nodes = [node];
  s.secret = '123456';
  s.port = 9090;
  return MH.ui.buildConfig();
}

const gen = () => MH.ui.buildConfig();

function resetWith(node) {
  const s = MH.ui.state;
  Object.assign(s, MH.defaultState(), { adBlock: false });
  s.nodes = [node];
  s.secret = '123456';
  s.port = 9090;
  return s;
}

// 渲染器会按 YAML 语义给 none、psk 这类值补双引号，断言要容忍可选的引号
const line = (k, v) => new RegExp(k + ': "?' + String(v).replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '"?\n');

// 2022-blake3 的 password 是 base64 密钥，内核按 cipher 校验解出的字节数，这里给对长度
const K16 = 'AAAAAAAAAAAAAAAAAAAAAA==';
const K32 = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
const ssKey = (m) => (String(m).toLowerCase() === '2022-blake3-aes-128-gcm' ? K16 : K32);
const ss = (method) => Object.assign(
  { type: 'ss', name: 'S1', server: '1.2.3.4', port: 8388,
    password: method && String(method).indexOf('2022-blake3-') === 0 ? ssKey(method) : 'p' },
  method === undefined ? {} : { method },
);
const vm = (method) => Object.assign(
  { type: 'vmess', name: 'V1', server: '1.2.3.4', port: 443,
    uuid: '11111111-1111-1111-1111-111111111111', aid: 0 },
  method === undefined ? {} : { method },
);
const sn = (psk, version) => Object.assign(
  { type: 'snell', name: 'N1', server: '1.2.3.4', port: 443, psk },
  version === undefined ? {} : { version },
);

const SS_OK = [
  'aes-128-gcm', 'aes-192-gcm', 'aes-256-gcm',
  'aes-128-cfb', 'aes-192-cfb', 'aes-256-cfb',
  'aes-128-ctr', 'aes-192-ctr', 'aes-256-ctr',
  'aes-128-gcm-siv', 'aes-256-gcm-siv',
  'rc4-md5', 'chacha20', 'chacha20-ietf', 'xchacha20',
  'chacha20-ietf-poly1305', 'xchacha20-ietf-poly1305', 'chacha8-ietf-poly1305',
  'none',
  '2022-blake3-aes-128-gcm', '2022-blake3-aes-256-gcm', '2022-blake3-chacha20-poly1305',
];

describe('ss：内核接受的 22 种 cipher 全部放行', () => {
  for (const m of SS_OK) {
    test('放行 ' + m, () => {
      expect(genWith(ss(m))).toMatch(line('cipher', m));
    });
  }
});

describe('ss：名单外的 cipher 在生成前拦下', () => {
  for (const m of ['foo-bar', 'rc4', 'dummy', 'plain', 'bf-cfb', 'salsa20']) {
    test('拦下 ' + m, () => {
      resetWith(ss(m));
      expect(gen).toThrow(/ss 加密方式不受内核支持/);
      expect(gen).toThrow(m);
    });
  }
});

describe('ss：大写自动归一（内核大小写敏感）', () => {
  test('AES-256-GCM → aes-256-gcm', () => {
    const y = genWith(ss('AES-256-GCM'));
    expect(y).toMatch(line('cipher', 'aes-256-gcm'));
    expect(y).not.toContain('AES-256-GCM');
  });

  test('Chacha20-Ietf-Poly1305 → 小写', () => {
    expect(genWith(ss('Chacha20-Ietf-Poly1305'))).toMatch(line('cipher', 'chacha20-ietf-poly1305'));
  });

  test('缺 method 时回落 aes-256-gcm', () => {
    expect(genWith(ss(undefined))).toMatch(line('cipher', 'aes-256-gcm'));
  });
});

describe('vmess：security 名单', () => {
  for (const m of ['auto', 'aes-128-gcm', 'chacha20-poly1305', 'none', 'zero']) {
    test('放行 ' + m, () => {
      expect(genWith(vm(m))).toMatch(line('cipher', m));
    });
  }

  test('大写归一 AES-128-GCM', () => {
    expect(genWith(vm('AES-128-GCM'))).toMatch(line('cipher', 'aes-128-gcm'));
  });

  test('拦下 foo-bar', () => {
    resetWith(vm('foo-bar'));
    expect(gen).toThrow(/vmess 加密方式不受内核支持/);
  });

  test('缺 method 时回落 auto', () => {
    expect(genWith(vm(undefined))).toMatch(line('cipher', 'auto'));
  });
});

describe('snell v6：psk 必须 12–255 字节', () => {
  test('11 字节被拦', () => {
    resetWith(sn('a'.repeat(11), 6));
    expect(gen).toThrow(/12–255 字节/);
    expect(gen).toThrow(/11 字节/);
  });

  test('12 字节放行', () => {
    expect(genWith(sn('a'.repeat(12), 6))).toMatch(line('psk', 'a'.repeat(12)));
  });

  test('255 字节放行', () => {
    expect(genWith(sn('a'.repeat(255), 6))).toContain('version: 6');
  });

  test('256 字节被拦', () => {
    resetWith(sn('a'.repeat(256), 6));
    expect(gen).toThrow(/12–255 字节/);
    expect(gen).toThrow(/256 字节/);
  });

  test('按 UTF-8 字节算：4 个汉字 = 12 字节，放行', () => {
    expect(genWith(sn('密钥密钥', 6))).toMatch(line('psk', '密钥密钥'));
  });

  test('按 UTF-8 字节算：3 个汉字 = 9 字节，被拦', () => {
    resetWith(sn('密钥密', 6));
    expect(gen).toThrow(/9 字节/);
  });

  test('v4 短 psk 不受限', () => {
    expect(genWith(sn('abc', 4))).toMatch(line('psk', 'abc'));
  });

  test('v5 短 psk 不受限', () => {
    expect(genWith(sn('abc', 5))).toMatch(line('psk', 'abc'));
  });

  test('无 version 时不校验（内核按 v4 处理）', () => {
    expect(genWith(sn('abc', undefined))).toMatch(line('psk', 'abc'));
  });
});
