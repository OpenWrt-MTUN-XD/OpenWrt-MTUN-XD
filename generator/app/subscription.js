/*!
 * iStoreOS-Mihomo-config 生成器 — 机场订阅一次性拉取
 *
 * 默认走 direct（强制 WAN 直连，绕开 fake-ip）；可显式勾选「经 TUN 拉取」切到 proxy。
 * 两条通道都只发一次请求，失败如实报错，不做任何自动降级：拿不到就报错。
 *
 * 不保存 URL、不定时刷新、不托管订阅。
 */
(function (root) {
  'use strict';

  var PAGE_DOC = root.document;
  if (!PAGE_DOC) return;

  var CGI_PATH = '/cgi-bin/mihomo-sub';
  var HOP_TIMEOUT = 75000;
  var TEMP_NOTE_MS = 8000;
  var inFlight = false;
  var hintText = '';
  var noteTimer = null;
  var PROXY_KEY = 'mihomo-sub-proxy';

  function proxyEnabled() {
    var el = PAGE_DOC.getElementById('sub-proxy');
    return !!(el && el.checked);
  }

  function restoreProxyPref() {
    var el = PAGE_DOC.getElementById('sub-proxy');
    if (!el) return;
    try {
      if (root.localStorage && root.localStorage.getItem(PROXY_KEY) === '1') el.checked = true;
    } catch (e) { /* ignore */ }
  }

  function saveProxyPref() {
    var el = PAGE_DOC.getElementById('sub-proxy');
    if (!el) return;
    try {
      if (root.localStorage) root.localStorage.setItem(PROXY_KEY, el.checked ? '1' : '0');
    } catch (e) { /* ignore */ }
  }

  function toast(msg, kind) {
    if (root.MH && root.MH.ui && root.MH.ui.toast) root.MH.ui.toast(msg, kind);
    else if (root.console && root.console.log) root.console.log('[sub] ' + msg);
  }

  function rememberHint() {
    var el = PAGE_DOC.getElementById('sub-note');
    hintText = el ? el.textContent : '';
  }

  function showNote(msg) {
    var el = PAGE_DOC.getElementById('sub-note');
    if (!el) return;
    el.textContent = msg;
    if (noteTimer) root.clearTimeout(noteTimer);
    noteTimer = root.setTimeout(function () {
      var cur = PAGE_DOC.getElementById('sub-note');
      if (cur) cur.textContent = hintText;
    }, TEMP_NOTE_MS);
  }

  function readSecret() {
    return (root.MHSecret && root.MHSecret.read) ? root.MHSecret.read() : '';
  }

  /**
   * 订阅拉取凭据：优先面板 secret；外部访客只有工具密码时，回退到 gate 记住的工具密码。
   * 写盘仍只走 apply.js 的 secret，不复用这里的回退。
   */
  function readAuth() {
    var secret = readSecret();
    if (secret) return secret;
    if (root.MHGate && typeof root.MHGate.tool === 'function') {
      var gateTool = root.MHGate.tool();
      if (gateTool) return gateTool;
    }
    try {
      return (root.localStorage && root.localStorage.getItem('mihomo-gen-tool')) || '';
    } catch (e) {
      return '';
    }
  }

  function probe(url) {
    var AC = root.AbortController;
    if (!AC) return Promise.resolve(false);
    var ac = new AC();
    var timer = root.setTimeout(function () { ac.abort(); }, 2500);
    return root.fetch(url, { method: 'GET', cache: 'no-store', signal: ac.signal })
      .then(function (r) { root.clearTimeout(timer); return r.status === 405; },
            function () { root.clearTimeout(timer); return false; });
  }

  var cgiCache = '';
  function findCgi() {
    if (cgiCache) return Promise.resolve(cgiCache);
    var loc = root.location;
    var proto = loc.protocol || 'http:';
    var same = proto + '//' + loc.host + CGI_PATH;
    return probe(same).then(function (ok) {
      if (ok) { cgiCache = same; return same; }
      if (proto === 'https:') return null;
      var fallback = 'http://' + loc.hostname + CGI_PATH;
      return probe(fallback).then(function (ok2) {
        if (ok2) cgiCache = fallback;
        return ok2 ? fallback : null;
      });
    });
  }

  function nodeCount() {
    var st = root.MH && root.MH.ui && root.MH.ui.state;
    return (st && Array.isArray(st.nodes)) ? st.nodes.length : 0;
  }

  function reasonMessage(status, text, reason) {
    var msg = String(text || '').trim();
    if (reason === 'no-secret') return 'mihomo 配置里没有 secret，订阅接口不可用';
    if (reason === 'bad-secret') return '凭据无效，无法拉取订阅';
    if (reason === 'no-auth') return '当前无法拉取订阅';
    if (reason === 'ssrf') return '不支持内网或本机地址';
    if (reason === 'no-space') return '路由器临时空间不足';
    if (reason === 'proxy-disabled') return '旧的 tun 参数已停用，请改用「经 TUN 拉取」';
    if (reason === 'proxy-unavailable') return '未找到可用的 TUN 分流';
    if (reason === 'dns-fail') return '无法解析订阅域名，或解析结果不可信';
    if (reason === 'direct-unavailable') return '直连不可用（WAN 接口缺失或无法绑定），请检查路由器默认路由';
    if (reason === 'html') return '订阅站返回网页而不是订阅内容：可能需要 IP 白名单、登录或浏览器验证，请向机场索取直连订阅地址';
    if (reason === 'forbidden') return '订阅站返回 403：CDN/WAF 拦截或 token 失效，需要浏览器验证的订阅，本工具拉不到，请向机场索取直连订阅地址';
    if (reason === 'no-curl') return '路由器没有 curl，请先安装 curl 和 ca-bundle';
    if (status === 401) return '访问校验失败，无法拉取订阅';
    if (status === 403) return msg || '订阅接口拒绝访问';
    if (status === 409) return msg || '服务端拒绝了这次订阅拉取';
    if (status === 413) return msg || '订阅内容超过 4 MiB';
    if (status === 504) return '订阅拉取超时';
    if (status === 507) return '路由器临时空间不足';
    if (status === 502) return msg || '订阅拉取失败';
    if (!status) return msg || '订阅拉取失败';
    return msg || ('订阅拉取失败（HTTP ' + status + '）');
  }

  function fetchHop(endpoint, url, secret, route) {
    // uhttpd 不传自定义 X-Sub-Route 头，因此 route 同时放进 query。
    var sep = endpoint.indexOf('?') === -1 ? '?' : '&';
    var hopUrl = endpoint + sep + 'route=' + route;
    var AC = root.AbortController;
    var ac = AC ? new AC() : null;
    var timer = ac ? root.setTimeout(function () { ac.abort(); }, HOP_TIMEOUT) : null;

    return root.fetch(hopUrl, {
      method: 'POST',
      cache: 'no-store',
      headers: {
        'Content-Type': 'text/plain;charset=utf-8',
        'Authorization': 'Bearer ' + secret,
        'X-Sub-Route': route
      },
      body: url,
      signal: ac ? ac.signal : undefined
    }).then(function (r) {
      return r.text().then(function (text) {
        if (timer) root.clearTimeout(timer);
        return {
          ok: r.ok,
          status: r.status,
          text: text,
          upstream: (r.headers && r.headers.get && r.headers.get('X-Sub-Upstream')) || '',
          reason: (r.headers && r.headers.get && r.headers.get('X-Sub-Reason')) || ''
        };
      });
    }).catch(function (e) {
      if (timer) root.clearTimeout(timer);
      if (e && (e.name === 'AbortError' || /abort/i.test(String(e.message || '')))) {
        return { ok: false, status: 0, timeout: true, text: '', reason: '' };
      }
      return { ok: false, status: 0, error: String(e && e.message || e), text: '', reason: '' };
    });
  }

  function parserReason(text) {
    if (root.MH.placeholderHint) {
      var ph = root.MH.placeholderHint(text);
      if (ph) return ph;
    }
    if (root.MH.formatHint) {
      var fh = root.MH.formatHint(text);
      if (fh) return fh;
    }
    if (root.MH.yamlError) {
      var ye = root.MH.yamlError();
      if (ye) return 'Clash YAML 格式有误：' + ye;
    }
    return '没有可导入的有效节点';
  }

  function importAndNote(text, input, routeLabel) {
    var before = nodeCount();
    var ok = root.MH.ui.importText(text);
    var after = nodeCount();

    if (ok && after > before) {
      input.value = '';
      showNote(routeLabel + '成功，已新增 ' + (after - before) + ' 个节点');
    } else if (ok && after === before) {
      showNote(routeLabel + '，没有新增节点（订阅里这些节点都已存在）');
    } else {
      var reason = parserReason(text);
      showNote(routeLabel + '，但没有可导入的节点：' + reason);
      toast(reason, 'err');
    }
  }

  function startFetch() {
    var input = PAGE_DOC.getElementById('sub-url');
    var btn = PAGE_DOC.getElementById('sub-fetch');
    if (!input || !btn || btn.disabled || inFlight) return;

    var url = String(input.value || '').trim();
    // 从机场面板网页复制时 & 常被转义成 &amp;，原样请求会 404
    url = url.replace(/&amp;/g, '&');
    if (!url) {
      toast('请先填写机场订阅地址', 'err');
      return;
    }
    if (!/^https?:\/\//i.test(url)) {
      toast('订阅地址只支持 http/https（填面板里的订阅链接，不要带 sub:// 之类的客户端前缀）', 'err');
      return;
    }
    var auth = readAuth();
    if (!auth) {
      toast('当前无法拉取订阅', 'err');
      return;
    }

    var route = proxyEnabled() ? 'proxy' : 'direct';
    var routeLabel = route === 'proxy' ? '经 TUN 拉取' : '直连拉取';
    var label = btn.textContent;
    inFlight = true;
    btn.disabled = true;
    btn.textContent = '拉取中…';
    showNote('正在' + routeLabel + '…');

    function done() {
      inFlight = false;
      btn.disabled = false;
      btn.textContent = label;
    }

    findCgi().then(function (endpoint) {
      if (!endpoint) throw new Error('无法连接订阅拉取接口');
      return fetchHop(endpoint, url, auth, route);
    }).then(function (res) {
      done();
      if (res.timeout) {
        showNote(routeLabel + '超时（超过 75 秒），请确认订阅站可达');
        toast('订阅拉取超时', 'err');
        return;
      }
      if (!res.ok) {
        var msg = reasonMessage(res.status, res.text, res.reason);
        showNote(routeLabel + '失败（HTTP ' + (res.status || 0) + '）：' + msg);
        toast(msg, 'err');
        return;
      }
      // 200 但正文是网页：机场的验证页 / 登录页，不是订阅内容。
      if (/^\s*</.test(res.text)) {
        var html = reasonMessage(0, '', 'html');
        showNote(routeLabel + '返回网页而不是订阅内容：' + html);
        toast(html, 'err');
        return;
      }
      if (!String(res.text || '').trim()) {
        showNote(routeLabel + '返回空正文，请稍后重试');
        toast('订阅内容为空', 'err');
        return;
      }
      importAndNote(res.text, input, routeLabel);
    }).catch(function (e) {
      done();
      var msg = (e && e.message) ? e.message : '订阅拉取失败';
      showNote(msg);
      toast(msg, 'err');
    });
  }

  function boot() {
    rememberHint();
    restoreProxyPref();
    var btn = PAGE_DOC.getElementById('sub-fetch');
    var input = PAGE_DOC.getElementById('sub-url');
    var proxy = PAGE_DOC.getElementById('sub-proxy');
    if (proxy) {
      proxy.addEventListener('change', function () {
        saveProxyPref();
        if (proxy.checked && input && String(input.value || '').trim()) startFetch();
      });
    }
    if (btn) btn.addEventListener('click', function () { startFetch(); });
    if (input) {
      input.addEventListener('keydown', function (e) {
        if (e.key === 'Enter') {
          e.preventDefault();
          startFetch();
        }
      });
    }
  }

  if (PAGE_DOC.readyState === 'loading') PAGE_DOC.addEventListener('DOMContentLoaded', boot);
  else boot();
})(typeof globalThis !== 'undefined' ? globalThis : this);
