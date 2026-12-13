import { describe, expect, test } from 'bun:test';
import { loadCore } from '../helpers/load.mjs';

const MH = loadCore();

/**
 * hysteria2 obfs / vless encryption / wireguard pre-shared-key 的生成前断言。
 * 证据是 mihomo v1.19.35 的 `-t`：
 *   - `obfs: foo` → unknown obfs type: foo；`obfs: Salamander` 同样拒（大小写敏感）
 *   - 有 obfs 无 obfs-password → missing obfs password
 *   - `encryption: foo` / `NONE` → invaild vless encryption value
 *   - `pre-shared-key: abc` → decode pre shared key: illegal base64 data
 */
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

const hy = (extra) => Object.assign(
  { type: 'hysteria2', name: 'H1', server: '1.2.3.4', port: 443, password: 'p' }, extra);
const vl = (extra) => Object.assign(
  { type: 'vless', name: 'V1', server: '1.2.3.4', port: 443,
    uuid: '11111111-1111-1111-1111-111111111111', tls: true }, extra);

const K32 = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
const wg = (extra) => Object.assign(
  { type: 'wireguard', name: 'W1', server: '1.2.3.4', port: 51820,
    'private-key': K32, 'public-key': K32, ip: '10.0.0.2/32' }, extra);

describe('hysteria2：obfs 只接受 salamander', () => {
  test('不开 obfs 放行', () => {
    expect(genWith(hy({}))).not.toMatch(/obfs:/);
  });

  test('salamander + 密码放行', () => {
    const y = genWith(hy({ obfs: 'salamander', obfs_password: 'x' }));
    expect(y).toMatch(line('obfs', 'salamander'));
    expect(y).toMatch(line('obfs-password', 'x'));
  });

  test('Salamander 归一为小写', () => {
    const y = genWith(hy({ obfs: 'Salamander', obfs_password: 'x' }));
    expect(y).toMatch(line('obfs', 'salamander'));
    expect(y).not.toContain('Salamander');
  });

  test('其他值被拦', () => {
    resetWith(hy({ obfs: 'foo', obfs_password: 'x' }));
    expect(gen).toThrow(/obfs 只支持 salamander/);
  });

  test('开了 obfs 缺密码被拦', () => {
    resetWith(hy({ obfs: 'salamander' }));
    expect(gen).toThrow(/obfs 密码/);
  });
});

describe('vless：encryption 只接受 none', () => {
  test('none 放行', () => {
    expect(genWith(vl({ encryption: 'none' }))).toMatch(line('encryption', 'none'));
  });

  test('NONE 归一为小写', () => {
    expect(genWith(vl({ encryption: 'NONE' }))).toMatch(line('encryption', 'none'));
  });

  test('其他值被拦', () => {
    resetWith(vl({ encryption: 'foo' }));
    expect(gen).toThrow(/encryption 只支持 none/);
  });

  test('不写 encryption 放行', () => {
    expect(genWith(vl({}))).not.toMatch(/encryption:/);
  });
});

describe('wireguard：pre-shared-key 必须是 base64', () => {
  test('不写 psk 放行', () => {
    expect(genWith(wg({}))).not.toMatch(/pre-shared-key:/);
  });

  test('合法 32 字节 psk 放行', () => {
    expect(genWith(wg({ psk: K32 }))).toMatch(line('pre-shared-key', K32));
  });

  test('非法 psk 被拦', () => {
    resetWith(wg({ psk: 'abc' }));
    expect(gen).toThrow(/pre-shared-key 需为 base64/);
  });

  test('peers 里的非法 psk 被拦', () => {
    resetWith(wg({
      'private-key': K32,
      peers: [{ 'public-key': K32, 'pre-shared-key': 'abc', 'allowed-ips': ['0.0.0.0/0'] }],
    }));
    expect(gen).toThrow(/pre-shared-key 需为 base64/);
  });
});
