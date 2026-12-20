import { describe, expect, test } from 'bun:test'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const SRC = readFileSync(join(HERE, '..', '..', 'app', 'apply.js'), 'utf8')

function makeEl(id) {
  return {
    id,
    hidden: true,
    disabled: false,
    textContent: '',
    style: {},
    listeners: {},
    parentNode: { insertBefore() {} },
    addEventListener(type, fn) {
      this.listeners[type] = fn
    }
  }
}

function load(opts = {}) {
  const btn = makeEl('apply-btn')
  const calls = []
  const toasts = []
  const tips = []
  btn.parentNode.insertBefore = (node) => tips.push(node)
  const postQueue = (opts.posts || []).slice()
  let generated = opts.generated || 'mode: rule\nproxies: []\n'

  const env = {
    document: {
      readyState: 'complete',
      getElementById: (id) => (id === 'apply-btn' ? btn : null),
      createElement: () => makeEl('span'),
      addEventListener() {}
    },
    location: {
      protocol: 'http:',
      host: 'router.lan',
      hostname: 'router.lan',
      origin: 'http://router.lan',
      pathname: '/ui/config/',
      search: '',
      hash: ''
    },
    setTimeout,
    clearTimeout,
    AbortController,
    fetch: (url, init) => {
      const method = (init && init.method) || 'GET'
      calls.push({ url: String(url), method, headers: init && init.headers, body: init && init.body })
      if (method === 'GET') {
        if (String(url).includes('rev=1')) {
          if (opts.revReject) return Promise.reject(opts.revReject)
          const status = opts.revStatus || 200
          return Promise.resolve({
            status,
            ok: status === 200,
            text: () => Promise.resolve(opts.revText === undefined ? 'rev-1' : opts.revText)
          })
        }
        return Promise.resolve({ status: 405, ok: false, text: () => Promise.resolve('only POST') })
      }
      const r = postQueue.shift() || { status: 200, text: 'ok 10 bytes (reload: api) rev=rev-2' }
      return Promise.resolve({
        status: r.status,
        ok: r.status >= 200 && r.status < 300,
        text: () => Promise.resolve(r.text || '')
      })
    },
    MH: {
      ui: {
        getGenerated: () => generated,
        toast: (msg, kind) => toasts.push({ msg, kind })
      }
    },
    MHSecret: { read: () => (opts.secret === undefined ? 'test-secret' : opts.secret) },
    MHGate: { run: (fn) => fn(), canLoad: () => (opts.canLoad === undefined ? true : opts.canLoad) },
    console: { log() {} }
  }

  new Function('globalThis', SRC)(env)
  return {
    btn,
    calls,
    toasts,
    tips,
    setGenerated: (v) => { generated = v },
    click: () => btn.listeners.click && btn.listeners.click()
  }
}

const wait = (ms = 20) => new Promise((r) => setTimeout(r, ms))
const posts = (calls) => calls.filter((c) => c.method === 'POST')

async function ready(app) {
  await wait()
  expect(app.btn.hidden).toBe(false)
  expect(typeof app.btn.listeners.click).toBe('function')
}

describe('写盘 revision 乐观锁（客户端）', () => {
  test('boot 读取 revision，每次 POST 带上当前 revision，成功后更新', async () => {
    const app = load()
    await ready(app)

    const revGets = app.calls.filter((c) => c.method === 'GET' && c.url.includes('rev=1'))
    expect(revGets.length).toBe(1)
    expect(revGets[0].headers.Authorization).toBe('Bearer test-secret')
    expect(posts(app.calls).length).toBe(0)

    app.click()
    await wait()
    expect(posts(app.calls).length).toBe(1)
    expect(posts(app.calls)[0].url).toContain('?rev=rev-1')
    expect(app.toasts.some((t) => t.msg === '已成功载入配置文件')).toBe(true)

    app.setGenerated('mode: rule\nproxies: []\n# second\n')
    app.click()
    await wait()
    expect(posts(app.calls).length).toBe(2)
    expect(posts(app.calls)[1].url).toContain('?rev=rev-2')
  })

  test('409 冲突提示刷新，且不推进本地 revision', async () => {
    const app = load({ posts: [{ status: 409, text: 'config changed since page loaded; refresh and retry' }] })
    await ready(app)
    app.click()
    await wait()
    expect(app.toasts.some((t) => t.msg.includes('配置已被其他操作修改'))).toBe(true)

    app.click()
    await wait()
    expect(posts(app.calls)[1].url).toContain('?rev=rev-1')
  })

  test('423 并发写提示稍后重试', async () => {
    const app = load({ posts: [{ status: 423, text: 'another config write is in progress; retry' }] })
    await ready(app)
    app.click()
    await wait()
    expect(app.toasts.some((t) => t.msg.includes('另一个配置写入正在进行'))).toBe(true)
  })

  test('写盘接口不支持 revision 时不显示按钮', async () => {
    const app = load({ revStatus: 405 })
    await wait()
    expect(app.btn.hidden).toBe(true)
    expect(posts(app.calls).length).toBe(0)
    expect(app.tips.some((t) => String(t.textContent).includes('写盘接口版本过旧'))).toBe(true)
  })

  test('未登录时不显示任何面板登录或绿点提示', async () => {
    const app = load({ secret: '' })
    await wait()
    expect(app.btn.hidden).toBe(true)
    expect(app.tips).toEqual([])
    expect(app.calls.length).toBe(0)
  })

  test('只下载权限提示不暴露 LuCI 或面板绿点入口', async () => {
    const app = load({ canLoad: false })
    await wait()
    expect(app.btn.hidden).toBe(true)
    const text = app.tips.map((t) => String(t.textContent)).join('\n')
    expect(text).toContain('只下载')
    expect(text).not.toContain('绿点')
    expect(text).not.toContain('LuCI')
  })
})
