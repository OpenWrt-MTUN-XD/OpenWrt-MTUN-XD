import { describe, expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const GEN = join(HERE, '..', '..');
const SRC_PATH = join(GEN, 'app', 'subscription.js');
const SRC = readFileSync(SRC_PATH, 'utf8');

// 订阅拉取只走 direct。这里用 stub DOM + 计数 fetch 把它真跑一遍，
// 断言重点是「一次请求定生死」：除 findCgi 的 probe（GET）外，不许有第二个 POST。
function makeEl(id) {
  return {
    id,
    textContent: '',
    value: '',
    disabled: false,
    listeners: {},
    parentNode: { insertBefore() {} },
    addEventListener(type, fn) { this.listeners[type] = fn; }
  };
}

function load(opts) {
  const o = opts || {};
  const els = {
    'sub-url': makeEl('sub-url'),
    'sub-fetch': makeEl('sub-fetch'),
    'sub-note': makeEl('sub-note'),
    'sub-proxy': makeEl('sub-proxy')
  };
  els['sub-fetch'].textContent = '拉取订阅';
  els['sub-proxy'].checked = !!o.proxy;
  els['sub-url'].value = 'https://sub.example.com/link?token=abc';
  els['sub-note'].textContent = '粘贴机场订阅链接';

  const calls = [];
  const toasts = [];
  const state = { nodes: [] };
  const queue = (o.res || []).slice();
  const probeStatus = o.probeStatus === undefined ? 405 : o.probeStatus;

  const env = {
    document: {
      readyState: 'complete',
      getElementById: (id) => els[id] || null,
      createElement: (tag) => makeEl(tag),
      addEventListener() {}
    },
    location: { protocol: 'http:', host: 'router.lan', hostname: 'router.lan' },
    // 定时器只登记不调度：showNote 的 8 秒回填不该在断言前触发。
    setTimeout: () => 1,
    clearTimeout: () => {},
    AbortController: class {
      constructor() { this.signal = { aborted: false }; }
      abort() { this.signal.aborted = true; }
    },
    fetch: (url, init) => {
      const method = (init && init.method) || 'GET';
      calls.push({ url: String(url), method, body: init && init.body, headers: init && init.headers });
      if (method === 'GET') {
        return Promise.resolve({ status: probeStatus, ok: false });
      }
      if (!queue.length) return Promise.reject(new Error('unexpected request'));
      const r = queue.shift();
      if (r.reject) return Promise.reject(r.reject);
      return Promise.resolve({
        ok: r.status >= 200 && r.status < 300,
        status: r.status,
        headers: { get: (k) => (r.headers && r.headers[k]) || '' },
        text: () => Promise.resolve(r.text === undefined ? '' : r.text)
      });
    },
    MH: {
      ui: {
        state,
        toast: (msg, kind) => toasts.push({ msg, kind }),
        importText: () => {
          const n = o.addNodes || 0;
          for (let i = 0; i < n; i++) state.nodes.push({ name: 'n' + i });
          return o.importOk !== false;
        }
      }
    },
    MHSecret: { read: () => (o.secret === undefined ? 'secret' : o.secret) },
    console: { log() {} }
  };
  if (o.tool) env.MHGate = { tool: () => o.tool };

  const fn = new Function('globalThis', SRC);
  fn(env);

  return {
    els,
    calls,
    toasts,
    state,
    click: () => els['sub-fetch'].listeners.click()
  };
}

const tick = () => new Promise((r) => setTimeout(r, 0));
const posts = (calls) => calls.filter((c) => c.method === 'POST');

async function run(opts) {
  const app = load(opts);
  app.click();
  await tick();
  await tick();
  return app;
}

describe('订阅拉取单通道', () => {
  test('T1 直连 200 + 正文：一次 POST、route=direct、导入成功', async () => {
    const app = await run({ addNodes: 2, res: [{ status: 200, text: 'proxies:\n  - name: a\n' }] });

    expect(posts(app.calls).length).toBe(1);
    expect(posts(app.calls).length).toBe(1);
    expect(posts(app.calls)[0].url).toContain('route=direct');
    expect(app.els['sub-note'].textContent).toContain('直连拉取成功');
    expect(app.els['sub-note'].textContent).toContain('2 个节点');
    expect(app.els['sub-url'].value).toBe('');
  });

  test('T1b 勾选经 TUN：一次请求、route=proxy', async () => {
    const app = await run({ proxy: true, addNodes: 1, res: [{ status: 200, text: 'proxies:\n  - name: a\n' }] });
    expect(posts(app.calls).length).toBe(1);
    expect(posts(app.calls)[0].url).toContain('route=proxy');
    expect(app.els['sub-note'].textContent).toContain('经 TUN 拉取成功');
  });

  test('T2 直连 200 但返回网页：一次请求，不再降级', async () => {
    const app = await run({ res: [{ status: 200, text: '<html><body>login</body></html>' }] });

    expect(posts(app.calls).length).toBe(1);
    expect(app.els['sub-note'].textContent).toContain('返回网页');
    expect(app.toasts.length).toBe(1);
    expect(app.toasts[0].kind).toBe('err');
  });

  test('T3 直连 502 dns-fail：一次请求，提示解析失败', async () => {
    const app = await run({
      res: [{ status: 502, text: 'DNS 查询失败，无法确认订阅目标', headers: { 'X-Sub-Reason': 'dns-fail' } }]
    });

    expect(posts(app.calls).length).toBe(1);
    expect(app.els['sub-note'].textContent).toContain('无法解析订阅域名');
  });

  test('T4 直连 409 proxy-disabled：一次请求，提示旧参数已停用', async () => {
    const app = await run({
      res: [{ status: 409, text: '旧参数 route=tun 已停用，代理拉取请改用 route=proxy', headers: { 'X-Sub-Reason': 'proxy-disabled' } }]
    });

    expect(posts(app.calls).length).toBe(1);
    expect(app.els['sub-note'].textContent).toContain('tun 参数已停用');
    expect(app.els['sub-note'].textContent).toContain('409');
  });

  test('T5 直连超时：一次请求，提示超时', async () => {
    const err = new Error('aborted');
    err.name = 'AbortError';
    const app = await run({ res: [{ reject: err }] });

    expect(posts(app.calls).length).toBe(1);
    expect(app.els['sub-note'].textContent).toContain('超时');
  });

  test('T6 直连 200 + 空正文：一次请求，提示空正文', async () => {
    const app = await run({ res: [{ status: 200, text: '   \n' }] });

    expect(posts(app.calls).length).toBe(1);
    expect(app.els['sub-note'].textContent).toContain('空正文');
  });

  test('T7 直连 200 + 正文但 0 新增：一次请求，不再生成重试按钮', async () => {
    const app = await run({ addNodes: 0, res: [{ status: 200, text: 'proxies:\n  - name: a\n' }] });

    expect(posts(app.calls).length).toBe(1);
    expect(app.els['sub-note'].textContent).toContain('没有新增节点');
    expect(app.els['sub-retry']).toBeUndefined();
  });

  test('T8 探测不到 CGI：只发 probe（GET），不发 POST，提示接口不可达', async () => {
    const app = await run({ probeStatus: 500 });

    expect(posts(app.calls).length).toBe(0);
    expect(app.calls.length).toBe(2); // same-origin + http 回退，两次 probe
    expect(app.calls.every((c) => c.method === 'GET')).toBe(true);
    expect(app.els['sub-note'].textContent).toContain('无法连接订阅拉取接口');
    expect(app.els['sub-note'].textContent).not.toContain('LuCI');
    expect(app.els['sub-note'].textContent).not.toContain('80 端口');
    expect(app.els['sub-note'].textContent).not.toContain('绿点');
  });

  test('T8b 未登录点击拉取订阅：不暴露面板登录或入口指引', async () => {
    const app = await run({ secret: '' });
    expect(posts(app.calls).length).toBe(0);
    expect(app.calls.length).toBe(0);
    expect(app.toasts.length).toBe(1);
    expect(app.toasts[0].msg).toContain('当前无法拉取订阅');
    for (const word of ['面板', '绿点', 'LuCI', '80 端口']) {
      expect(app.toasts[0].msg).not.toContain(word);
    }
  });

  test('T8c 只有工具密码时：外部入口可用工具密码拉取订阅', async () => {
    const app = await run({
      secret: '',
      tool: 'tool-pass',
      addNodes: 1,
      res: [{ status: 200, text: 'proxies:\n  - name: a\n' }]
    });
    expect(posts(app.calls).length).toBe(1);
    expect(posts(app.calls)[0].headers.Authorization).toBe('Bearer tool-pass');
    expect(app.els['sub-note'].textContent).toContain('直连拉取成功');
  });
});

// 只对代码断言：头注释里提到 bypass 的对象（内核透明代理 / fake-ip）属于正常术语。
function stripComments(src) {
  return src
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/(^|[^:])\/\/.*$/gm, '$1');
}

describe('订阅拉取静态约束', () => {
  test('T9 代码里不再出现 forceTun / lastUrl / route=tun', () => {
    const code = stripComments(SRC);
    expect(/route=tun/.test(code)).toBe(false);
    expect(/forceTun/.test(code)).toBe(false);
    expect(/lastUrl/.test(code)).toBe(false);
  });

  test('T9b 只有一处 route 注入，直连/代理由显式开关决定', () => {
    const hits = SRC.match(/route=/g) || [];
    expect(hits.length).toBe(1);
    expect(SRC).toContain("var hopUrl = endpoint + sep + 'route=' + route;");
    expect(SRC).toContain("var route = proxyEnabled() ? 'proxy' : 'direct';");
  });

  test('T9c 面向用户的提示不含面板入口线索', () => {
    const code = stripComments(SRC);
    for (const word of ['面板登录', '面板密码', '绿点', 'LuCI', '80 端口']) {
      expect(code).not.toContain(word);
    }
  });
});
