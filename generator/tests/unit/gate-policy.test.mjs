import { describe, expect, test } from 'bun:test'
import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const gate = readFileSync(new URL('../../app/gate.js', import.meta.url), 'utf8')
const haproxy = readFileSync(new URL('../../../deploy/mihomo-haproxy.sh', import.meta.url), 'utf8')
const button = readFileSync(new URL('../../deploy/btn.js', import.meta.url), 'utf8')
const sub = readFileSync(new URL('../../deploy/mihomo-sub', import.meta.url), 'utf8')
const luciView = readFileSync(new URL('../../../package/www/luci-static/resources/view/mtun-xd/generator.js', import.meta.url), 'utf8')
const repoRoot = fileURLToPath(new URL('../../../', import.meta.url))

function docsSiteFiles(dir) {
  const files = []
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    if (entry.name === 'node_modules') continue
    const full = join(dir, entry.name)
    if (entry.isDirectory()) files.push(...docsSiteFiles(full))
    else if (/\.(md|json|mjs?|cjs|ts|mts|vue|html?|txt|ya?ml|css|sh)$/i.test(entry.name)) files.push(full)
  }
  return files
}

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

  test('用户可见源码与公开文档不再出现工具密码查询/菜单', () => {
    const targets = [
      join(repoRoot, 'generator/deploy/generator.sh'),
      join(repoRoot, 'README.md'),
      ...docsSiteFiles(join(repoRoot, 'docs-site'))
    ]
    const banned = [/show_tool_password/, /看工具密码/, /工具密码见/, /cat .*mihomo-toolpass/]
    for (const file of targets) {
      const text = readFileSync(file, 'utf8')
      for (const pattern of banned) expect(text).not.toMatch(pattern)
    }
  })

  test('配置工具登录页不再使用工具密码文案', () => {
    const html = readFileSync(new URL('../../index.html', import.meta.url), 'utf8')
    expect(html).not.toContain('placeholder="工具密码"')
    expect(html).not.toContain('aria-label="工具密码"')
    expect(html).toContain('placeholder="密码"')
  })

  test('LuCI 同源走面板入口，不让 #tool 被代理塞进请求行（HAProxy 400）', () => {
    expect(luciView).toContain("window.sessionStorage.setItem('mihomo-gen-from-panel', '1')")
    expect(luciView).toContain('if (viaHttp && panel.secret)')
    expect(luciView).toContain("var loadPw = sameOriginEntry ? Promise.resolve('') : fs.exec(C.SCRIPT, ['toolpass'])")
    expect(luciView).toContain("return loadPw.then(function (pw) {")
    expect(luciView).toContain("src += '&panel_entry=1'")
    expect(luciView).toContain("else if (pw) src += '#tool=' + encodeURIComponent(pw)")
  })

  test('慢网不闪密码框：可信入口立即放行，后台静默验密，无自动 reveal', () => {
    expect(gate).toContain('if (earlyFromPanel && earlyPanelEntry && earlySecret) {')
    expect(gate).toContain('verify(earlySecret).then(function (good) {')
    expect(gate).toContain('网络差：保留本地 secret，后台静默失败，绝不弹密码框')
    expect(gate).not.toContain('armReveal();   // 卡住了才亮卡片')
    expect(gate).not.toContain('var REVEAL_MS')
  })
})
