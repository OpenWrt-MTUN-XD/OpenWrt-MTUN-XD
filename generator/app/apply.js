/*!
 * iStoreOS-Mihomo-config 生成器 — 「载入配置文件」
 *
 * 点了之后把最近一次生成的配置 POST 给路由器上的 CGI，由它替换 /etc/mihomo/config.yaml 并让
 * mihomo 重载（见 deploy/mihomo-apply）；mihomo 的 API 不能写文件。
 *
 * 注意：只有两条直接写盘的路 —— ① 本页自己的 origin（隧道 / DNAT 都把那个口映射到 uhttpd 80）；
 * ② 同一主机的协议默认端口，仅适用于 http 页面。无法访问时直接报错并给出下一步；「信箱」机制已移除。
 * 注意：只写文件、不做热载到内存（PUT /configs 只改内存、重启回滚）；按钮只在拿到 secret 且探到
 * 写盘接口可用时才显示；仅使用 secret.js 选定的凭据，不进行多密码轮询。
 */
(function (root) {
  'use strict';

  var PAGE_DOC = root.document;   // 不要用 doc 这个名字：函数内 var doc 会遮蔽它
  if (!PAGE_DOC) return;

  function toast(msg, kind) {
    if (root.MH && root.MH.ui && root.MH.ui.toast) root.MH.ui.toast(msg, kind);
    else if (root.console && root.console.log) root.console.log('[apply] ' + msg);
  }

  /**
   * 取 mihomo 的 secret，无法获取返回空串 —— 调用方据此决定不显示按钮。
   * 实现在 secret.js 里（<head> 先加载），这里只转发，保证只有一份实现。
   */
  function readSecret() {
    return (root.MHSecret && root.MHSecret.read) ? root.MHSecret.read() : '';
  }

  // 写盘口怎么找（顺序很要紧，命中就不试后面的）：
  //   ① 本页自己的 origin —— 隧道 / DNAT 都把那个口映射到机器上的 uhttpd 80。
  //   ② 同一主机的协议默认口（http → 80），给「页面开在 9090、CGI 在 80」那种布局兜底。
  // 注意：不再有写死的 58080 —— 页面跟写盘口现在天生同源，留着只会多等一次 2.5 秒超时。
  var CGI_PATH = '/cgi-bin/mihomo-apply';

  function cgiUrl(base, port) {
    return base + (port ? ':' + port : '') + CGI_PATH;
  }

  /**
   * 同源那条的探测只认 405：写盘 CGI 对普通 GET 回 `405`，是这条路真通到
   * 写盘口的铁证。注意：不能用「有响应就算」的松判据 —— 页面开在 :9090 时同源打的是内核
   * 自己的 API，它对 /cgi-bin/mihomo-apply 回 404，必须排掉才能落到协议默认口那条。
   */
  function probeCgi(url) {
    var AC = root.AbortController;
    if (!AC) return Promise.resolve(false);
    var ac = new AC();
    var timer = setTimeout(function () { ac.abort(); }, 2500);
    return root.fetch(url, { method: 'GET', cache: 'no-store', signal: ac.signal })
      .then(function (r) { clearTimeout(timer); return r.status === 405; },
            function () { clearTimeout(timer); return false; });
  }

  /**
   * 找出写盘 CGI 在哪个端口。不能写死端口（各台 uhttpd 露出来的口不一样），探不到就返回
   * null，调用方据此报错。注意：串行探测、不要并发 —— 两个接口都通时会重复写入两次。
   */
  function findCgi(base) {
    var loc = root.location;
    // ① 先试本页自己的 origin（端口就是地址栏那个，隧道 / 映射成多少都行），且不缓存探测
    //    结果：口子可能随映射或换网变化。页面由 uhttpd 发时这条必中。
    var sameOrigin = (loc.protocol || 'http:') + '//' + loc.host + CGI_PATH;
    return probeCgi(sameOrigin).then(function (ok) {
      if (ok) return sameOrigin;

      // ② 同一主机的协议默认口，只对 http 页面有意义（页面在 9090、CGI 在 80）。https 页面
      //    不试这一档：等于去试 443，白等 2.5 秒；真在 443 上页面本身也就开在 443，① 已命中。
      if (loc.protocol === 'https:') return null;
      // 此处同样严格判定 405：uhttpd 在、但 CGI 未安装时它返回 404/302，放宽判据会显示按钮、点击必然失败。
      return probeCgi(cgiUrl(base, 0)).then(function (ok2) {
        return ok2 ? cgiUrl(base, 0) : null;
      });
    });
  }

  /**
   * 读取当前 config.yaml 的 revision。写盘时带上它，服务端做乐观锁：
   * 页面打开后配置被别的标签页/面板/CLI 改过，载入会得到 409，不会静默覆盖。
   * 接口不支持（旧 CGI 返回 405 等）时调用方不显示写盘按钮，避免退回无保护写入。
   */
  function fetchRevision(url, secret) {
    var AC = root.AbortController;
    var ac = AC ? new AC() : null;
    var timer = ac ? root.setTimeout(function () { ac.abort(); }, 8000) : null;
    return root.fetch(url + '?rev=1', {
      method: 'GET',
      cache: 'no-store',
      headers: { 'Authorization': 'Bearer ' + secret },
      signal: ac ? ac.signal : undefined
    }).then(function (r) {
      return r.text().then(function (text) {
        if (timer) root.clearTimeout(timer);
        if (!r.ok) {
          var e = new Error('revision HTTP ' + r.status);
          e.status = r.status;
          throw e;
        }
        var rev = String(text || '').trim();
        if (!rev) throw new Error('empty revision');
        return rev;
      }, function (e) {
        if (timer) root.clearTimeout(timer);
        throw e;
      });
    }, function (e) {
      if (timer) root.clearTimeout(timer);
      throw e;
    });
  }

  /**
   * 只读读取 WAN 环境（GET ?net=1，Bearer secret）：默认路由设备的 MTU 最小值 + 是否有 IPv6 默认路由。
   * 页面先用静态经验值渲染，拿到结果后交给 ui.setNetEnv 刷新；失败 / 旧接口 / 无权限都静默忽略，
   * 保持回退，不弹错。
   */
  function fetchNetEnv(url, secret) {
    var AC = root.AbortController;
    var ac = AC ? new AC() : null;
    var timer = ac ? root.setTimeout(function () { ac.abort(); }, 8000) : null;
    var done = function () { if (timer) root.clearTimeout(timer); };
    return root.fetch(url + '?net=1', {
      method: 'GET',
      cache: 'no-store',
      headers: { 'Authorization': 'Bearer ' + secret },
      signal: ac ? ac.signal : undefined
    }).then(function (r) {
      return r.text().then(function (body) {
        done();
        if (!r.ok) return null;
        var info;
        try { info = JSON.parse(body); } catch (e) { return null; }
        if (!info || typeof info !== 'object') return null;
        if (root.MH && root.MH.ui && typeof root.MH.ui.setNetEnv === 'function') {
          root.MH.ui.setNetEnv(info);
        }
        return info;
      });
    }).catch(function () {
      done();
      return null;
    });
  }

  /**
   * 读取路由器上当前生效的 config.yaml（GET ?dump=1，Bearer secret）。
   * 只读、禁止缓存；内容含凭据，必须与写盘同一道鉴权。
   */
  function fetchCurrentConfig(url, secret) {
    var AC = root.AbortController;
    var ac = AC ? new AC() : null;
    var timer = ac ? root.setTimeout(function () { ac.abort(); }, 15000) : null;
    return root.fetch(url + '?dump=1', {
      method: 'GET',
      cache: 'no-store',
      headers: { 'Authorization': 'Bearer ' + secret },
      signal: ac ? ac.signal : undefined
    }).then(function (r) {
      return r.text().then(function (text) {
        if (timer) root.clearTimeout(timer);
        if (!r.ok) {
          var e = new Error('dump HTTP ' + r.status);
          e.status = r.status;
          throw e;
        }
        if (!text) throw new Error('empty config');
        return text;
      }, function (e) {
        if (timer) root.clearTimeout(timer);
        throw e;
      });
    }, function (e) {
      if (timer) root.clearTimeout(timer);
      throw e;
    });
  }

  function backupFileName(now) {
    var d = now || new Date();
    function p(n) { return (n < 10 ? '0' : '') + n; }
    return 'mtun-xd-config-' + d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate())
      + '-' + p(d.getHours()) + p(d.getMinutes()) + '.yaml';
  }

  function downloadCurrentConfig(cfg, url) {
    return fetchCurrentConfig(url, cfg.secret).then(function (text) {
      if (!root.Blob || !root.URL || !root.URL.createObjectURL) {
        toast('当前浏览器不支持下载备份', 'err');
        return;
      }
      var blob = new root.Blob([text], { type: 'text/plain;charset=utf-8' });
      var objUrl = root.URL.createObjectURL(blob);
      var a = PAGE_DOC.createElement('a');
      a.href = objUrl;
      a.download = backupFileName();
      if (PAGE_DOC.body && PAGE_DOC.body.appendChild) PAGE_DOC.body.appendChild(a);
      a.click();
      if (a.remove) a.remove();
      root.setTimeout(function () { root.URL.revokeObjectURL(objUrl); }, 0);
      toast('已下载当前配置备份', 'ok');
    }, function (e) {
      var s = e && e.status;
      if (s === 401 || s === 403) toast('面板密码不对，无法读取当前配置', 'err');
      else if (s === 404) toast('路由器上没有 config.yaml', 'err');
      else if (s === 405) toast('写盘接口版本过旧，不支持备份 —— 请更新套件', 'err');
      else toast('读取当前配置失败', 'err');
    });
  }

  function restoreFromText(cfg, url, text) {
    var body = String(text == null ? '' : text);
    if (!body.trim()) { toast('备份文件为空，无法恢复', 'err'); return; }
    var bytes = body.length;
    try {
      if (root.Blob) bytes = new root.Blob([body]).size;
    } catch (e) { /* 退回字符长度估算 */ }
    if (bytes > 10485760) { toast('备份文件超过 10 MiB，拒绝恢复', 'err'); return; }
    if (!/(^|\n)\s*(mixed-port|port|socks-port|external-controller):/.test(body)) {
      toast('备份文件不是有效的 mihomo 配置（缺少端口或 external-controller 字段）', 'err');
      return;
    }
    if (!root.confirm || !root.confirm('恢复会用备份文件覆盖当前生效的 config.yaml，确定继续？')) return;
    cfg.url = url;
    try {
      var yamlDoc = null;
      if (root.MH && typeof root.MH.yamlLoad === 'function') yamlDoc = root.MH.yamlLoad(body);
      else if (root.jsyaml && typeof root.jsyaml.load === 'function') yamlDoc = root.jsyaml.load(body);
      cfg.hasAdblock = !!(yamlDoc && yamlDoc['rule-providers'] && yamlDoc['rule-providers'].adblock);
    } catch (e) {
      cfg.hasAdblock = false;
    }
    writeFile(cfg, body, true);
  }

  /**
   * 写盘。密码只用面板里那一把（见 secret.js）：一台面板管一台，不试别的、也不弹框问，
   * 密码不对就直接报错。
   */
  /**
   * 载入成功后瞄一眼广告清单拉没拉下来（只在本页同源能问到内核时才查）。清单走 jsDelivr
   * （约 4 MB），首次要几秒到几十秒，所以轮询几次再下结论，免得一上来读到 ruleCount=0 就误报。
   */
  function checkAdblock(secret, tries) {
    if (!root.fetch || !root.location || !root.location.origin) return;
    var left = tries == null ? 6 : tries;
    root.fetch(root.location.origin + '/providers/rules', {
      cache: 'no-store',
      headers: { Authorization: 'Bearer ' + secret }
    }).then(function (r) {
      return r.ok ? r.json() : null;
    }).then(function (j) {
      if (!j) return;                       // 同源不是内核（页面在 uhttpd 上）→ 跳过
      var p = j.providers && j.providers.adblock;
      if (p && p.ruleCount > 0) return;     // 拉下来了
      if (left > 1) { root.setTimeout(function () { checkAdblock(secret, left - 1); }, 5000); return; }
      toast('广告清单尚未拉取（内核 ruleCount = 0）—— 请稍后重试', 'err');
    }, function () { /* 问不到就跳过 */ });
  }

  function writeFile(cfg, yaml, restored) {
    // A-3′：按钮级防重复 —— 双击/回车上屏都只发一次写盘请求
    var btn = PAGE_DOC.getElementById('apply-btn');
    if (btn && btn.disabled) return;
    var label = btn ? btn.textContent : '';
    if (btn) { btn.disabled = true; btn.textContent = '载入中…'; }
    function done() {
      if (btn) { btn.disabled = false; btn.textContent = label; }
    }

    function post(secret) {
      // A-1′：写盘要跑 mihomo -t（最长 25s）、候选探测和重载；给 90s 上限覆盖正常慢路径。
      // ⚠️ uhttpd 默认 script_timeout 60s 会先终止 CGI：超时/中断提示必须说明结果未知、刷新确认。
      var ac = root.AbortController ? new root.AbortController() : null;
      var timer = ac ? root.setTimeout(function () { ac.abort(); }, 90000) : null;
      var url = cfg.url;
      if (cfg.revision) url += '?rev=' + encodeURIComponent(cfg.revision);
      root.fetch(url, {
        method: 'POST',
        // 带 Authorization 就不是简单请求，浏览器会先发 OPTIONS 预检；CGI 那边已把
        // Authorization 列进 Allow-Headers，否则会被拦掉。
        headers: {
          'Content-Type': 'text/plain;charset=utf-8',
          'Authorization': 'Bearer ' + secret
        },
        body: yaml,
        signal: ac ? ac.signal : undefined
      }).then(function (r) {
        // 超时要一直管到 body 读完：CGI 是一次性输出，但「头到了、body 卡住」也该有上限
        return r.text().then(function (text) {
          if (timer) root.clearTimeout(timer);
          return { ok: r.ok, status: r.status, text: text };
        });
      }).then(function (res) {
        done();
        // 成功就说成功：设备身份地址栏已经写着，不用在提示里重复。
        if (res.ok) {
          // CGI 回的是 `ok <字节数> (reload: api (地址) | restart | none)`，**none 是失败**：
          // 文件已写入，但内核未加载任何内容，此时不能报告「已载入配置文件」。
          var m = /reload:\s*([^\s)]+)/.exec(res.text || '');
          if (m && m[1] === 'none') {
            toast('配置已写入文件，但内核未加载 —— 需重启内核生效：/etc/init.d/mihomo restart', 'err');
            return;
          }
          if (!m) {
            // A-2′：没拿到 reload 字段（CGI 改版 / 老格式）→ 跟 none 同级谨慎，别谎报成功
            toast('配置已写入，但未获取到内核重载结果 —— 请在路由器上确认是否已生效', 'err');
            return;
          }
          // 服务端在成功回包末尾带 rev=<新 revision>；下次载入用它。
          var rv = /(?:^|\s)rev=([^\s]+)/.exec(res.text || '');
          if (rv && rv[1]) {
            cfg.revision = rv[1];
          } else {
            toast('配置已写入，但未拿到新版本号 —— 请刷新页面后再继续操作', 'err');
            return;
          }
          if (restored) {
            // 恢复成功后 revision 已是恢复后配置的版本。页面表单仍是恢复前的旧内容，
            // 再点「载入配置文件」会带新 rev 通过校验，把刚恢复的配置覆盖掉 —— 标记过期，apply() 拦截。
            cfg.staleForm = true;
            toast('恢复成功：备份已生效并重载内核；旧表单已锁定，继续手改请编辑备份 YAML 后再恢复', 'ok');
          } else {
            toast('已成功载入配置文件', 'ok');
          }
          // 只在**这份配置里真有 adblock 规则集**时才去盯它 —— 否则用户没勾广告拦截，30 秒后会
          // 莫名收到一条「广告清单还没拉下来（ruleCount = 0）」的红字。
          if (cfg.hasAdblock) checkAdblock(secret);
          return;
        }

        if (res.status === 401 || res.status === 403) {
          toast('载入失败：面板密码不对（' + res.status + '）—— 请在 mihomo 面板中核对密码', 'err');
          return;
        }
        if (res.status === 409) {
          toast('载入失败：配置已被其他操作修改 —— 请刷新页面后重新载入', 'err');
          return;
        }
        if (res.status === 423) {
          toast('载入失败：另一个配置写入正在进行 —— 请稍后重试', 'err');
          return;
        }

        var msg = res.text;
        try { msg = JSON.parse(res.text).message || msg; } catch (e) { /* 不是 JSON 就用原文 */ }
        toast('载入失败：' + (msg || res.status), 'err');
      }).catch(function (e) {
        done();
        if (timer) root.clearTimeout(timer);
        if (e && (e.name === 'AbortError' || /abort/i.test(String(e.message || '')))) {
          toast('未在 90 秒内收到写盘回执 —— 写盘可能仍在执行，请刷新页面确认配置是否已生效，不要连续重复点击', 'err');
          return;
        }
        toast('载入请求中断或连接失败 —— 写盘结果未知，请刷新页面确认配置是否已生效', 'err');
      });
    }

    post(cfg.secret);
  }

  /**
   * 只换 secret —— 「输错就换」那把紧急开关。
   *
   * 注意：浏览器手里没有当前 config.yaml（`GET /configs` 只吐 general），所以换密码只能让路由器
   * 上的 CGI 去改：`POST …/mihomo-apply?rotate=1` 只动 `secret:` 那一行。
   * 注意：认证用**旧的那把**（调用时机正是面板密码不对）；手里没有旧的那把就换不动 —— 这正是
   * 他人误输也无法改密的原因，勿作为缺陷删除。无法访问写盘接口时直接失败，不走需等待 cron 的信箱。
   */
  function rotate(oldSecret) {
    var d = derive();
    if (!d.base) return Promise.reject(new Error('没有可用的地址'));
    return findCgi(d.base).then(function (url) {
      // ⚠️ 把试过哪些口写进报错里 —— 这条链是**静默**跑的，出问题时只有这几个字能帮你定位
      if (!url) throw new Error('无法连接写盘接口（已依次尝试：本页 origin / 协议默认端口）');
      // 这条链在「工具密码连错 3 次」时跑，门是 setBusy(true) 状态：POST 挂住会让门永远
      // 停在「校验中」，所以同样给 60s 上限。
      var ac = root.AbortController ? new root.AbortController() : null;
      var timer = ac ? root.setTimeout(function () { ac.abort(); }, 60000) : null;
      return root.fetch(url + '?rotate=1', {
        method: 'POST',
        headers: { Authorization: 'Bearer ' + oldSecret },
        body: '',
        signal: ac ? ac.signal : undefined
      }).then(function (r) {
        return r.text().then(function (text) {
          if (timer) root.clearTimeout(timer);
          if (!r.ok) {
            throw new Error('HTTP ' + r.status + ' ' + (text || '').trim().slice(0, 40) + ' @ ' + url);
          }
          return text;
        });
      });
    });
  }

  function apply(cfg, url) {
    // B-2：双击的第二下在这里就挡掉 —— 否则会多弹一条「正在载入…」
    var btn = PAGE_DOC.getElementById('apply-btn');
    if (btn && btn.disabled) return;
    if (cfg.staleForm) {
      toast('当前表单是恢复前的旧内容，不能直接载入 —— 刷新会清空表单，请重新导入节点；或编辑备份 YAML 后再恢复', 'err');
      return;
    }
    var yaml = (root.MH && root.MH.ui && root.MH.ui.getGenerated)
      ? root.MH.ui.getGenerated() : '';
    if (!yaml) { toast('请先导入节点生成配置', 'err'); return; }
    // url 是开页面时探好的（探不通压根不显示按钮）；万一那之后口子没了，writeFile 的报错会说出原因。
    if (!url) { toast('无法连接写盘接口', 'err'); return; }

    toast('正在载入…', 'ok');
    cfg.url = url;
    // 这份配置到底有没有广告清单（决定载入后要不要盯 ruleCount）：生成器勾了「广告拦截」
    // 才会写 `rule-providers: / adblock:`。
    // 用 YAML 解析判断「有没有 rule-providers.adblock」，不再猜文本形态。
    // 2/4 空格缩进、flow 写法、字段顺序怎么变都不会静默失效（tab 缩进本身就是非法 YAML）。
    try {
      // ⚠️ 变量名不能叫 doc —— 模块级的 doc 是 document，函数里再 var doc 会把它遮蔽掉，
      //    apply() 开头的 PAGE_DOC.getElementById 直接抛 TypeError，表现就是「点载入没反应」。
      var yamlDoc = null;
      if (root.MH && typeof root.MH.yamlLoad === 'function') yamlDoc = root.MH.yamlLoad(yaml);
      else if (root.jsyaml && typeof root.jsyaml.load === 'function') yamlDoc = root.jsyaml.load(yaml);
      cfg.hasAdblock = !!(yamlDoc && yamlDoc['rule-providers'] && yamlDoc['rule-providers'].adblock);
    } catch (e) {
      cfg.hasAdblock = false;   // 解析不了就不盯 ruleCount，不影响写盘
    }
    writeFile(cfg, yaml);
  }

  /**
   * 写盘接口不写死 —— 从「本页是怎么被访问到的」推出来：同一台主机（端口另探，见 findCgi），
   * 协议跟着本页走，免得 https 页面去调 http 被当成混合内容拦掉。
   * 注意：「监听地址」这里一个字都不碰，固定走出厂默认 127.0.0.1，要改自己在框里填。
   */
  function derive() {
    var loc = root.location;
    var host = loc && loc.hostname;
    if (!host) return {};
    return { base: (loc.protocol || 'http:') + '//' + host };
  }

  function install(cfg, url) {
    var btn = PAGE_DOC.getElementById('apply-btn');
    if (!btn) return;
    if (!url) {
      // 无法访问写盘接口 ⇒ 不显示「载入配置文件」（信箱已移除，点击同样无效），但必须说明原因。
      var tip = PAGE_DOC.createElement('span');
      tip.style.cssText = 'font-size:13px; line-height:1.6; color:#8a93a0;';
      tip.textContent = '本机无法连接写盘接口 —— 从 LuCI 的「配置工具」页进（该页使用 80 端口），'
        + '或将本机 80 端口映射/转发出来';
      btn.parentNode.insertBefore(tip, btn);
      return;
    }
    btn.hidden = false;
    btn.textContent = '载入配置文件';
    btn.addEventListener('click', function () { apply(cfg, url); });

    var backupBtn = PAGE_DOC.getElementById('backup-btn');
    if (backupBtn) {
      backupBtn.hidden = false;
      backupBtn.addEventListener('click', function () { downloadCurrentConfig(cfg, url); });
    }
    var restoreBtn = PAGE_DOC.getElementById('restore-btn');
    var restoreFile = PAGE_DOC.getElementById('restore-file');
    if (restoreBtn && restoreFile) {
      restoreBtn.hidden = false;
      restoreBtn.addEventListener('click', function () { restoreFile.click(); });
      restoreFile.addEventListener('change', function () {
        var file = restoreFile.files && restoreFile.files[0];
        if (!file) return;
        if (file.size > 10485760) {
          toast('备份文件超过 10 MiB，拒绝恢复', 'err');
          restoreFile.value = '';
          return;
        }
        var reader = new root.FileReader();
        reader.onload = function () {
          restoreFromText(cfg, url, String(reader.result || ''));
          restoreFile.value = '';
        };
        reader.onerror = function () {
          toast('读取备份文件失败', 'err');
          restoreFile.value = '';
        };
        reader.readAsText(file);
      });
    }
  }

  function showApplyTip(text) {
    var btn = PAGE_DOC.getElementById('apply-btn');
    if (!btn) return;
    var tip = PAGE_DOC.createElement('span');
    tip.style.cssText = 'font-size:13px; line-height:1.6; color:#8a93a0;';
    tip.textContent = text;
    btn.parentNode.insertBefore(tip, btn);
  }

  function boot() {
    if (!root.fetch) return;

    var secret = readSecret();
    if (!secret) {
      // 没登录（面板里没有、也没过登录门）→ 不装「载入配置文件」。
      // 不向页面输出登录/入口提示，避免给外部访客提供面板或绿点线索；只留控制台调试日志。
      if (root.console && root.console.log) {
        root.console.log('[apply] 无法获取 secret —— 不显示「载入配置文件」（有意为之）');
      }
      return;
    }

    var gate = root.MHGate;
    if (gate && typeof gate.canLoad === 'function' && !gate.canLoad()) {
      // 仅从非可信入口进入（直接打开本页）→ 允许生成/下载，不开放写盘；不提示提权入口。
      var b = PAGE_DOC.getElementById('apply-btn');
      if (b) {
        var tip = PAGE_DOC.createElement('span');
        tip.style.cssText = 'font-size:13px; line-height:1.6; color:#8a93a0;';
        tip.textContent = '当前是「只下载」权限，可以生成、复制、下载配置';
        b.parentNode.insertBefore(tip, b);
      }
      return;
    }

    var d = derive();
    if (!d.base) return;

    // 先探测写盘接口是否可达，再决定是否显示按钮：信箱已移除，无法访问时点击无效，故不显示（并附原因）。
    var cfg = { secret: secret };
    findCgi(d.base).then(function (url) {
      if (!url) { install(cfg, url); return; }
      // 与 revision 并行；失败静默，页面保持静态回退。
      fetchNetEnv(url, secret);
      fetchRevision(url, secret).then(function (rev) {
        cfg.revision = rev;
        install(cfg, url);
      }, function (e) {
        if (e && (e.status === 401 || e.status === 403)) {
          showApplyTip('面板密码校验失败，无法启用并发保护 —— 请重新登录面板后再试');
        } else if (e && e.status === 405) {
          showApplyTip('写盘接口版本过旧，未启用并发保护 —— 请刷新页面或重新安装配置工具');
        } else {
          showApplyTip('无法读取当前配置版本，未启用并发保护 —— 请刷新页面后重试');
        }
      });
    });
  }

  // 给登录门用：它那个「输错就换」的紧急开关要通过这里走（端口探测那套只写一份）。
  root.MHApply = { rotate: rotate };

  // 过完登录校验后执行：校验会把通过的 secret 写入 localStorage，否则单独打开时按钮不会出现。
  function start() {
    if (root.MHGate && typeof root.MHGate.run === 'function') root.MHGate.run(boot);
    else boot();
  }

  if (PAGE_DOC.readyState === 'loading') PAGE_DOC.addEventListener('DOMContentLoaded', start);
  else start();
})(typeof globalThis !== 'undefined' ? globalThis : this);
