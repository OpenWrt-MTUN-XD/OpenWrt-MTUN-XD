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
    files: [],
    value: '',
    listeners: {},
    parentNode: { insertBefore() {} },
    addEventListener(type, fn) {
      this.listeners[type] = fn
    },
    click() {
      if (this.listeners.click) return this.listeners.click()
    }
  }
}

function load(opts = {}) {
  const els = {
    'apply-btn': makeEl('apply-btn'),
    'backup-btn': makeEl('backup-btn'),
    'restore-btn': makeEl('restore-btn'),
    'restore-file': makeEl('restore-file')
  }
  const calls = []
  const toasts = []
  const downloads = []
  const confirms = []
  const postQueue = (opts.posts || []).slice()
  const configText = opts.configText || 'mode: rule\nmixed-port: 7890\nsecret: s\n'

  class FakeFileReader {
    readAsText(file) {
      this.result = file._text || ''
      if (this.onload) this.onload()
    }
  }

  const env = {
    document: {
      readyState: 'complete',
      body: {
        appendChild(node) {
          downloads.push({ href: node.href, filename: node.download })
        }
      },
      getElementById: (id) => els[id] || null,
      createElement: (tag) => makeEl(tag),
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
    Blob,
    URL: {
      createObjectURL: () => 'blob:test-backup',
      revokeObjectURL() {}
    },
    FileReader: FakeFileReader,
    confirm: (msg) => {
      confirms.push(msg)
      return opts.confirm === undefined ? true : opts.confirm
    },
    fetch: (url, init) => {
      const method = (init && init.method) || 'GET'
      calls.push({ url: String(url), method, headers: init && init.headers, body: init && init.body })
      if (method === 'GET') {
        if (String(url).includes('rev=1')) {
          return Promise.resolve({ status: 200, ok: true, text: () => Promise.resolve('rev-1') })
        }
        if (String(url).includes('dump=1')) {
          return Promise.resolve({ status: 200, ok: true, text: () => Promise.resolve(configText) })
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
        getGenerated: () => 'mode: rule\nproxies: []\n',
        toast: (msg, kind) => toasts.push({ msg, kind })
      }
    },
    MHSecret: { read: () => 'test-secret' },
    MHGate: { run: (fn) => fn(), canLoad: () => true },
    console: { log() {} }
  }

  new Function('globalThis', SRC)(env)
  return { els, calls, toasts, downloads, confirms }
}

const wait = (ms = 30) => new Promise((r) => setTimeout(r, ms))
const posts = (calls) => calls.filter((c) => c.method === 'POST')

async function ready(app) {
  await wait()
  expect(app.els['backup-btn'].hidden).toBe(false)
  expect(app.els['restore-btn'].hidden).toBe(false)
  expect(typeof app.els['backup-btn'].listeners.click).toBe('function')
}

describe('配置备份与恢复（客户端）', () => {
  test('备份请求带 ?dump=1 与 Authorization', async () => {
    const app = load()
    await ready(app)
    await app.els['backup-btn'].click()
    await wait()

    const dump = app.calls.find((c) => c.method === 'GET' && c.url.includes('dump=1'))
    expect(dump).toBeTruthy()
    expect(dump.url).not.toContain('rev=1')
    expect(dump.headers.Authorization).toBe('Bearer test-secret')
    expect(app.toasts.some((t) => t.msg === '已下载当前配置备份')).toBe(true)
  })

  test('备份文件名形如 mtun-xd-config-YYYYMMDD-HHmm.yaml', async () => {
    const app = load()
    await ready(app)
    await app.els['backup-btn'].click()
    await wait()
    expect(app.downloads.length).toBe(1)
    expect(app.downloads[0].filename).toMatch(/^mtun-xd-config-\d{8}-\d{4}\.yaml$/)
  })

  test('恢复时 POST 体等于备份原文，并带当前 revision', async () => {
    const app = load()
    await ready(app)
    const text = 'mode: rule\nmixed-port: 7890\nsecret: s\nproxies: []\n'
    app.els['restore-file'].files = [{ size: text.length, _text: text }]
    app.els['restore-file'].listeners.change()
    await wait()

    expect(posts(app.calls).length).toBe(1)
    expect(posts(app.calls)[0].url).toContain('?rev=rev-1')
    expect(posts(app.calls)[0].body).toBe(text)
    expect(app.confirms.some((m) => m.includes('恢复会用备份文件覆盖'))).toBe(true)
    expect(app.toasts.some((t) => t.msg.includes('恢复成功') && t.msg.includes('旧表单已锁定'))).toBe(true)
  })

  test('超过 10 MiB 或非 YAML 备份不发写盘请求', async () => {
    const app = load()
    await ready(app)

    app.els['restore-file'].files = [{ size: 10485761, _text: 'mode: rule\n' }]
    app.els['restore-file'].listeners.change()
    await wait()
    expect(posts(app.calls).length).toBe(0)

    app.els['restore-file'].files = [{ size: 16, _text: 'not yaml\n' }]
    app.els['restore-file'].listeners.change()
    await wait()
    expect(posts(app.calls).length).toBe(0)
    expect(app.toasts.some((t) => t.msg.includes('不是有效的 mihomo 配置'))).toBe(true)
    expect(app.confirms.length).toBe(0)
  })

  test('恢复成功后旧表单不能再载入，备份仍可用', async () => {
    const app = load()
    await ready(app)
    const text = 'mode: rule\nmixed-port: 7890\nsecret: s\nproxies: []\n'
    app.els['restore-file'].files = [{ size: text.length, _text: text }]
    app.els['restore-file'].listeners.change()
    await wait()
    expect(posts(app.calls).length).toBe(1)
    expect(app.toasts.some((t) => t.msg.includes('恢复成功') && t.msg.includes('旧表单已锁定') && t.kind === 'ok')).toBe(true)

    app.els['apply-btn'].click()
    await wait()
    expect(posts(app.calls).length).toBe(1)
    expect(app.toasts.some((t) => t.msg.includes('不能直接载入') && t.msg.includes('刷新会清空表单'))).toBe(true)

    const before = app.calls.filter((c) => c.method === 'GET' && c.url.includes('dump=1')).length
    await app.els['backup-btn'].click()
    await wait()
    expect(app.calls.filter((c) => c.method === 'GET' && c.url.includes('dump=1')).length).toBe(before + 1)
  })
})
