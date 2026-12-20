import { describe, expect, test } from 'bun:test'
import { readFileSync } from 'node:fs'

const gate = readFileSync(new URL('../../app/gate.js', import.meta.url), 'utf8')
const haproxy = readFileSync(new URL('../../../deploy/mihomo-haproxy.sh', import.meta.url), 'utf8')

describe('配置工具入口策略', () => {
  test('直接打开 /ui/config/ 不提供登录，只保留 LuCI iframe 与面板绿点入口', () => {
    expect(gate).toContain('function deny()')
    expect(gate).toContain('blocked = true;')
    expect(gate).toContain('if (blocked) return;')
    expect(gate).toContain("desc.textContent = '无法访问'")
    expect(gate).toContain('var luFrame = inFrame &&')
    expect(gate).toContain('var fromLu = luFrame ? takeToolFromHash()')
    expect(gate).toContain('if (fromPanel && secret)')
    expect(gate).toContain('deny();')
    expect(gate).not.toContain('if (secret && isTool(tool))')
    expect(gate).not.toContain("ask('', { tool: tool, panel: secret })")
    expect(gate).not.toContain('此入口不提供登录')
  })

  test('HAProxy 对直接打开 /ui/config/ 返回 HTTP 403', () => {
    expect(haproxy).toContain('acl config_doc path /ui/config /ui/config/ /ui/config/index.html')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc !config_ui_ref !config_luci_ref')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc config_cross_site')
  })
})
