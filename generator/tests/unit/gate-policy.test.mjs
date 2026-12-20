import { describe, expect, test } from 'bun:test'
import { readFileSync } from 'node:fs'

const gate = readFileSync(new URL('../../app/gate.js', import.meta.url), 'utf8')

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
})
