import { describe, expect, test } from 'bun:test'
import { readFileSync } from 'node:fs'

const gate = readFileSync(new URL('../../app/gate.js', import.meta.url), 'utf8')
const haproxy = readFileSync(new URL('../../../deploy/mihomo-haproxy.sh', import.meta.url), 'utf8')
const button = readFileSync(new URL('../../deploy/btn.js', import.meta.url), 'utf8')
const sub = readFileSync(new URL('../../deploy/mihomo-sub', import.meta.url), 'utf8')
const luciView = readFileSync(new URL('../../../package/www/luci-static/resources/view/mtun-xd/generator.js', import.meta.url), 'utf8')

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

  test('探路失败/非 mihomo 在 HTTP 下 fail-closed，仅 file:// 预览放行', () => {
    expect(gate).not.toContain('不是 mihomo 发的页面（本地静态服务器 / file://）—— 没部署东西，直接放行。')
    expect(gate).not.toContain('open();   // 探路都炸了')
    expect(gate).toContain('仅 file:// 本地静态预览放行；HTTP 下探路失败或非 mihomo 一律拒绝。')
    expect(gate).toContain('// 探路失败/异常保持关闭（fail-closed）；仅 file:// 本地预览除外。')
    expect((gate.match(/root\.location\.protocol === 'file:'/g) || []).length).toBe(2)
  })

  test('LuCI 探活请求也带 noframe=1', () => {
    expect(luciView).toContain("fetch(base + '?noframe=1', { cache: 'no-store' })")
    expect(luciView).not.toContain("fetch(base, { cache: 'no-store' })")
  })

  test('HAProxy 规范化顺序、同源 Referer 校验与 LuCI 强制 noframe=1', () => {
    const idx = (s) => haproxy.indexOf(s)
    const iDecode = idx('http-request normalize-uri percent-decode-unreserved')
    const iMerge = idx('http-request normalize-uri path-merge-slashes')
    const iDot = idx('http-request normalize-uri path-strip-dot\n')
    const iDotdot = idx('http-request normalize-uri path-strip-dotdot')
    expect(iDecode).toBeGreaterThan(-1)
    expect(iMerge).toBeGreaterThan(iDecode)
    expect(iDot).toBeGreaterThan(iMerge)
    expect(iDotdot).toBeGreaterThan(iDot)

    expect(haproxy).not.toContain('hdr_sub(Referer)')
    expect(haproxy).toContain('expose-experimental-directives')
    expect(haproxy).toContain('http-request set-var-fmt(txn.req_origin) http://%[req.hdr(Host),lower] if !{ ssl_fc }')
    expect(haproxy).toContain('http-request set-var-fmt(txn.req_origin) https://%[req.hdr(Host),lower] if { ssl_fc }')
    expect(haproxy).toContain("http-request set-var(txn.ref_path) req.hdr(Referer),lower,'regsub(")
    expect(haproxy).toContain("acl ref_same_origin req.hdr(Referer),lower")
    expect(haproxy).toContain('strcmp(txn.req_origin) eq 0')
    expect(haproxy).toContain('acl ref_path_ui var(txn.ref_path) -m beg /ui/')
    expect(haproxy).toContain('acl ref_path_config var(txn.ref_path) -m beg /ui/config/')
    expect(haproxy).toContain('acl ref_path_luci var(txn.ref_path) -m beg /cgi-bin/luci/')

    expect(haproxy).toContain('http-request deny deny_status 403 if config_area !config_doc !ref_same_origin')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_area !config_doc !config_panel_asset !ref_path_config')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_area !config_doc config_panel_asset !ref_path_ui')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_area !config_doc config_panel_asset ref_path_config')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc !ref_same_origin')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc !ref_path_luci !ref_path_ui')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc !ref_path_luci ref_path_config')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc ref_path_ui !ref_path_config !config_entry_panel')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc ref_path_ui !ref_path_config !config_cookie')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc ref_path_luci !config_entry_luci')
    expect(haproxy).toContain('http-request deny deny_status 403 if config_doc ref_path_luci config_dest_doc')
    expect(haproxy).toContain('acl config_encoded path_reg -i ^/ui(/|$).*%')

    expect(button).toContain("document.cookie = 'mtun_xd_config_entry=1; path=/; SameSite=Lax'")
    expect(button).toContain("location.assign('./config/?panel_entry=1')")
  })

  test('订阅接口不再接受工具密码', () => {
    expect(sub).not.toContain('MIHOMO_SUB_TOOLFILE')
    expect(sub).not.toContain('want_tool')
    expect(sub).toContain('认证复用 mihomo 自己的 secret，不新增钥匙')
  })
})
