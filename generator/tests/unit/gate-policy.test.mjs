import { describe, expect, test } from 'bun:test'
import { readFileSync } from 'node:fs'

const gate = readFileSync(new URL('../../app/gate.js', import.meta.url), 'utf8')
const haproxy = readFileSync(new URL('../../../deploy/mihomo-haproxy.sh', import.meta.url), 'utf8')
const button = readFileSync(new URL('../../deploy/btn.js', import.meta.url), 'utf8')
const sub = readFileSync(new URL('../../deploy/mihomo-sub', import.meta.url), 'utf8')

describe('配置工具入口策略', () => {
  test('直接打开 /ui/config/ 不提供登录，只保留 LuCI iframe 与面板绿点入口', () => {
    expect(gate).toContain('function deny()')
    expect(gate).toContain('blocked = true;')
    expect(gate).toContain('if (blocked) return;')
    expect(gate).toContain("desc.textContent = '无法访问'")
    expect(gate).toContain('var luFrame = inFrame &&')
    expect(gate).toContain('var fromLu = luFrame ? takeToolFromHash()')
    expect(gate).toContain('var panelEntry =')
    expect(gate).toContain('if (fromPanel && panelEntry && secret)')
    expect(gate).toContain('deny();')
    expect(gate).not.toContain('if (secret && isTool(tool))')
    expect(gate).not.toContain("ask('', { tool: tool, panel: secret })")
    expect(gate).not.toContain('此入口不提供登录')
  })

  test('HAProxy 对非绿点/非 LuCI 的配置工具请求返回 HTTP 403', () => {
    expect(haproxy).toContain('acl config_area path_reg ^/ui/config(/|$)')
    expect(haproxy).toContain('acl config_doc path /ui/config /ui/config/ /ui/config/index.html')
    expect(haproxy).toContain('expose-experimental-directives')
    expect(haproxy).toContain('http-request normalize-uri path-merge-slashes')
    expect(haproxy).toContain('http-request normalize-uri path-strip-dotdot')
    expect(haproxy).toContain('http-request normalize-uri percent-decode-unreserved')
    expect(haproxy).toContain('acl config_encoded path_reg -i ^/ui(/|$).*%')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_area config_cross_site')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_area !config_doc !config_ref_self !config_panel_asset')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_area !config_doc config_panel_asset !config_ref_panel')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc !config_ref_panel !config_ref_luci')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc config_ref_panel !config_entry_panel')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc config_ref_panel !config_cookie')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc config_ref_luci config_dest_doc')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc config_ref_luci config_dest_iframe !config_entry_luci')
    expect(button).toContain("document.cookie = 'mtun_xd_config_entry=1; path=/; SameSite=Lax'")
    expect(button).toContain("location.assign('./config/?panel_entry=1')")
  })

  test('订阅接口不再接受工具密码', () => {
    expect(sub).not.toContain('MIHOMO_SUB_TOOLFILE')
    expect(sub).not.toContain('want_tool')
    expect(sub).toContain('认证复用 mihomo 自己的 secret，不新增钥匙')
  })
})
