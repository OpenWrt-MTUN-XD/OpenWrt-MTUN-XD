'use strict';
'require fs';
'require baseclass';

/*
 * Mihomo 管理套件 —— 三个页面（控制面板 / 配置工具 / 维护中心）的公共件。
 * 注意：顶上标签用主题原生的 `#tabmenu`（menu.d 正好是「一个父节点挂三个 view 子节点」），
 * 不要自绘、也不要隐藏；另外 LuCI 的 require 只认类，必须 baseclass.extend（否则整页空白）。
 */

// 注意：脚本名 / 日志名要跟 /usr/sbin/mtun-xd 里的常量一致
var SCRIPT = '/usr/sbin/mtun-xd';
// 「自己好」正在跑 —— 同一页里两条触发路径（探活失败 + 没挂上）别并发跑两遍 ensure。
var healing = false;
var themeMo = null;
var themeQ = null;
var themeOnQ = null;

return baseclass.extend({
	SCRIPT: SCRIPT,
	LOG: '/tmp/mtun-xd.log',
	DONE: '/tmp/mtun-xd.done',

	// 把这一页撑满到「页脚上方」：页脚（Powered by LuCI …）就始终落在底边。
	// 主题那层还有自己的 margin/padding，撑完要按超出量缩回来（不然多 16px 撑出滚动条）。
	// 三个页面共用的版式：标签条/页脚 margin、内容顶部偏移、撑满页脚上方
	layout: function (root) {
		var st = document.getElementById('mh-layout-css');
		if (!st) {
			st = document.createElement('style');
			st.id = 'mh-layout-css';
			document.head.appendChild(st);
		}
		st.textContent = 'body[data-page^="admin-services-mtun-xd"] #tabmenu{margin-top:-7px} ' +
			'body[data-page^="admin-services-mtun-xd"] footer{margin-top:-17px} ' +
			'body[data-page^="admin-services-mtun-xd"] #maincontent .container{padding:0}';
		root.style.marginTop = '-13px';
		this.fill(root);
		this.connTests();
		return root;
	},

	fill: function (node) {

		var apply = function () {
			var f = document.querySelector('#maincontent footer');
			var fh = f ? f.getBoundingClientRect().height : 0;
			// 注意：夹到 0 —— 页面滚下去之后 top 是负的，不夹的话每 resize 一次高度就多长一截。
			var top = Math.max(0, node.getBoundingClientRect().top);
			// iOS Safari 的底部工具栏会盖住布局视口下沿；window.innerHeight 仍包含被盖住的部分。
			// 用 visualViewport.height 把 iframe 收到真正可见的底边，避免最后一张卡被浏览器栏遮住。
			var vh = window.innerHeight;
			if (window.visualViewport && window.visualViewport.height) {
				vh = Math.min(vh, window.visualViewport.height);
			}
			var h = Math.max(200, Math.floor(vh - top - fh));
			node.style.minHeight = h + 'px';
			var sc = document.querySelector('.main');
			var over = sc ? (sc.scrollHeight - sc.clientHeight) : 0;
			if (over > 0) node.style.minHeight = Math.max(200, Math.floor(h - over)) + 'px';
		};
		node.style.display = 'flex';
		node.style.flexDirection = 'column';
		apply();
		if (this._mhFillRaf && window.cancelAnimationFrame) window.cancelAnimationFrame(this._mhFillRaf);
		this._mhFillRaf = window.requestAnimationFrame ? window.requestAnimationFrame(apply) : 0;
		if (this._mhFillTimer) clearTimeout(this._mhFillTimer);
		this._mhFillTimer = setTimeout(apply, 300);
		// 同一个页面重渲染时会再进一次 fill —— 老的监听先摘掉，别越攒越多
		// 用 window 级单例：LuCI 进页是新实例，挂在 this 上的监听摘不掉，切三次页就攒三个
		if (window.__mhFillApply) window.removeEventListener('resize', window.__mhFillApply);
		window.__mhFillApply = apply;
		window.addEventListener('resize', apply);
		if (window.visualViewport && window.visualViewport.addEventListener) {
			if (window.__mhFillVVApply) window.visualViewport.removeEventListener('resize', window.__mhFillVVApply);
			window.__mhFillVVApply = apply;
			window.visualViewport.addEventListener('resize', apply);
		}
	},

	// 顶部标签栏右侧的三个连通性检测：百度 / 谷歌 / GitHub。
	// 每个服务用指定地址：HTTP 页面走 HTTP、HTTPS 页面走 HTTPS（实测 HTTP 首击更低）。
	// 进入页面时自动检测一次（三张并行）；点击卡片可随时复测。
	// 注入 Argon 原生 #tabmenu 的 ul.tabs 尾部（不重绘标签栏、不改变 menu.d）。
	connTests: function () {
		var ICON_BAIDU = '<svg viewBox="0 0 40 40" aria-hidden="true"><g fill="#2932e1"><ellipse cx="7.5" cy="15" rx="3.4" ry="4.7" transform="rotate(-28 7.5 15)"/><ellipse cx="15.5" cy="9.5" rx="3.5" ry="4.8" transform="rotate(-8 15.5 9.5)"/><ellipse cx="24.5" cy="9.5" rx="3.5" ry="4.8" transform="rotate(8 24.5 9.5)"/><ellipse cx="32.5" cy="15" rx="3.4" ry="4.7" transform="rotate(28 32.5 15)"/><path d="M20 17.5c-5.2 0-11.5 6.3-11.5 12.1 0 4.1 3 6.4 6.1 6.4 2 0 3.3-.9 5.4-.9s3.4.9 5.4.9c3.1 0 6.1-2.3 6.1-6.4 0-5.8-6.3-12.1-11.5-12.1z"/></g></svg>';
		var ICON_GOOGLE = '<svg viewBox="0 0 48 48" aria-hidden="true"><path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/><path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/><path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/><path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/></svg>';
		var ICON_GITHUB = '<svg viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12"/></svg>';
		var proto = (window.location && window.location.protocol === 'https:') ? 'https:' : 'http:';
		var ITEMS = [
			{ label: '百度连接', host: 'www.baidu.com', path: '/', icon: ICON_BAIDU },
			{ label: '谷歌连接', host: 'www.google.com', path: '/generate_204', icon: ICON_GOOGLE },
			{ label: 'GitHub连接', host: 'github.com', path: '/', icon: ICON_GITHUB }
		];
		ITEMS.forEach(function (it) { it.url = proto + '//' + it.host + it.path; });
		var run = function (it, btn) {
			if (btn.getAttribute('data-busy') === '1') return;
			var state = btn.querySelector('.mh-conn-state');
			var ctrl = (typeof AbortController !== 'undefined') ? new AbortController() : null;
			var timer = 0;
			var done = false;
			var best = -1;
			var tryNo = 0;
			var finish = function (ok, text) {
				if (done) return;
				done = true;
				clearTimeout(timer);
				btn.removeAttribute('data-busy');
				btn.setAttribute('data-state', ok ? 'ok' : 'err');
				state.textContent = text;
			};
			btn.setAttribute('data-busy', '1');
			btn.setAttribute('data-state', 'busy');
			state.textContent = '检测中…';
			timer = setTimeout(function () {
				if (ctrl) { try { ctrl.abort(); } catch (e) {} }
				if (best >= 0) finish(true, best.toFixed(2) + ' ms');
				else finish(false, '连接失败');
			}, 2000);
			var probe = function () {
				var t0 = (window.performance && window.performance.now) ? window.performance.now() : Date.now();
				var url = it.url + (it.url.indexOf('?') < 0 ? '?' : '&') + '_mh=' + Date.now() +
					Math.random().toString(36).slice(2, 6);
				var opts = { method: 'HEAD', mode: 'no-cors', cache: 'no-store', credentials: 'omit' };
				if (ctrl) opts.signal = ctrl.signal;
				fetch(url, opts).then(function () {
					if (done) return;
					var now = (window.performance && window.performance.now) ? window.performance.now() : Date.now();
					var ms = Math.max(0, now - t0);
					best = (best < 0) ? ms : Math.min(best, ms);
					tryNo += 1;
					if (tryNo < 2) probe();
					else finish(true, best.toFixed(2) + ' ms');
				}, function () {
					if (done) return;
					tryNo += 1;
					if (tryNo < 2) probe();
					else if (best >= 0) finish(true, best.toFixed(2) + ' ms');
					else finish(false, '连接失败');
				});
			};
			probe();
		};
		var autoRun = function (li) {
			Array.prototype.forEach.call(li.querySelectorAll('.mh-conn-card'), function (btn, i) {
				run(ITEMS[i], btn);
			});
		};
		var mount = function () {
			var tabs = document.querySelector('#tabmenu ul.tabs');
			if (!tabs) return false;
			if (tabs.querySelector('.mh-conn-tests')) return true;
			var li = document.createElement('li');
			li.className = 'mh-conn-tests';
			li.setAttribute('aria-label', '网络连接检测');
			ITEMS.forEach(function (it) {
				var btn = document.createElement('button');
				btn.type = 'button';
				btn.className = 'mh-conn-card';
				btn.title = '进入页面自动检测' + it.label + '；点击可复测（HEAD 探测 2 次取最低，按页面协议选 HTTP / HTTPS）';
				btn.setAttribute('aria-label', '检测' + it.label + '延迟');
				btn.innerHTML = '<span class="mh-conn-ico">' + it.icon + '</span>' +
					'<span class="mh-conn-txt"><span class="mh-conn-label">' + it.label + '</span>' +
					'<span class="mh-conn-state" role="status">检测中…</span></span>';
				btn.addEventListener('click', function () { run(it, btn); });
				li.appendChild(btn);
			});
			tabs.appendChild(li);
			autoRun(li);
			return true;
		};
		if (mount()) return;
		var tries = 0;
		var wait = function () {
			if (mount()) return;
			if (tries++ < 50) setTimeout(wait, 100);
		};
		wait();
	},

	// 面板地址 / 端口 / secret / 外部前缀：交给套件脚本的 `panelinfo` 返回 JSON。
	// 以前直接读 /etc/mihomo/config.yaml —— 那会把节点密码、订阅地址一整套暴露给 ACL，
	// 现在只取这四个字段（用户 2026-11-17 采纳审查建议）。
	readPanel: function () {
		// failed 用来区分「panelinfo 没跑成」和「config.yaml 没写 external-ui」：
		// 两者在界面上是两条完全不同的提示，混用会提示「未安装」。
		var fallback = { host: '127.0.0.1', port: '9090', secret: '', ui: '', failed: true };
		return fs.exec(SCRIPT, ['panelinfo']).then(function (res) {
			var out = String((res && res.stdout) || '').trim();
			if (!out) return fallback;
			try {
				var o = JSON.parse(out);
				return {
					host: o.host || fallback.host,
					port: o.port || fallback.port,
					secret: o.secret || '',
					ui: o.ui || '',
					failed: false
				};
			} catch (e) { return fallback; }
		}).catch(function () { return fallback; });
	},

	// 面板静态站在哪个 URL 前缀下 —— 就是 config.yaml 里的 external-ui（默认 ui）。
	// 注意：套件不碰人家已有的配置，那台可能写的是别的名字（dashboard…），页面里别写死 /ui/。
	uiPath: function (panel) {
		var u = String((panel && panel.ui) || 'ui').replace(/^\/+|\/+$/g, '');
		return u ? '/' + u + '/' : '/ui/';
	},

	// 内核的口子从**当前页面的 origin** 能不能打到：不信 `expose status` 的瞬时返回值（会偶发 false、
	// 误报「绑回环」），`/version` 匿名 401 / 认证 200 就足以证明同源反代已经通。
	exposeOn: function () {
		if (!window.fetch || !window.location || !window.location.origin)
			return Promise.resolve(false);
		return window.fetch(window.location.origin + '/version', {
			cache: 'no-store',
			credentials: 'same-origin'
		}).then(function (res) {
			// 只认 200 / 401：401 是内核要求认证（说明反代通了），403 可能是中间层拦的，不能算通
			return res.status === 200 || res.status === 401;
		}).catch(function () { return false; });
	},

	// 「自己好」：没挂到 uhttpd 上（pkg 模式装的 / 手动 apk add / 上一版漏的）或挂着但地址已不通
	// （「载入配置文件」换过监听）⇒ 打开这页就后台补一次；注意 `expose off` 过的 ensure 认标记，别硬来。
	selfHeal: function () {
		// 防打转：刚补过（20 秒内）就别再来，免得"补完还是打不开"时整页死循环；
		// 但不能做成"这个会话只补一次" —— 来回「载入配置文件」会反复撞上，那样得关标签页重开。
		try {
			var t = parseInt(sessionStorage.getItem('mhs-expose-healed') || '0', 10);
			if (t && (Date.now() - t) < 20000) return;
		} catch (e) {}
		// 同一页里探活失败和「没挂上」两条路都会调 selfHeal（间隔 2.5 秒），不挡一下会并发跑两遍
		// ensure（= 两次 uhttpd 重启）。
		if (healing) return;
		healing = true;
		var self = this;
		// 每一轮一个序号：新的接管后，旧的 setaTimeout/step 循环看到序号变了就自己退出，
		// 不会出现"30 秒兜底解锁了、旧循环还在跑"导致两遍 ensure。
		var seq = this._mhHealSeq = (this._mhHealSeq || 0) + 1;
		setTimeout(function () { if (seq === self._mhHealSeq) healing = false; }, 30000);
		var tries = 0;
		// 现在就记一笔（不是成功后）：要么 20 秒内不再触发，要么彻底不触发；唯独不能"失败了也每帧重来"。
		try { sessionStorage.setItem('mhs-expose-healed', String(Date.now())); } catch (e) {}
		var done = function () {
			// 挂好之后这一页本该走同源那条 —— **整页重来一次**最干净。
			// 注意：不能就地换 iframe 的 src，这一趟"探活失败"可能已经把它从文档里摘掉了。
			window.location.reload();
		};
		// 判"修好没有"看的是 **ensure 的结论**（它自己会真去探内核），不是 `expose status` ——
		// status 只看 uhttpd 里挂着没有，内核死了也照样回 on ⇒ 会无限重载页面。
		var step = function () {
			if (seq !== self._mhHealSeq) return;   // 已被新一轮接管
			if (tries >= 5) { healing = false; return; }
			tries += 1;
			fs.exec(SCRIPT, ['expose', 'ensure']).then(function (res) {
				if (((res && res.stdout) || '').trim() === 'on') { done(); return; }
				setTimeout(step, 2000);
			}, function () {
				// uhttpd 重启会把回包切断 —— 隔一会儿再问一次
				setTimeout(step, 2000);
			});
		};
		step();
	},

	// 监听地址是不是"只有本机能访问"（127.0.0.1 / ::1 / localhost）
	loopbackOnly: function (host) {
		return /^(127\.|::1(?::\d+)?$|\[::1\](?::\d+)?$|localhost(?::\d+)?$)/i.test(String(host || ''));
	},

	// ── 主题：三页只跟路由器 ────────────────────────────────────────────────
	// Argon 把当前明暗写在 <html data-argon-mode>；未使用 Argon 时退回系统的 prefers-color-scheme。
	themeNow: function () {
		var a = document.documentElement.getAttribute('data-argon-mode');
		if (a === 'light' || a === 'dark') return a;
		return (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) ? 'dark' : 'light';
	},

	themeApply: function () {
		var self = this;
		if (!document.getElementById('mh-luci-theme')) {
			var st = document.createElement('style');
			st.id = 'mh-luci-theme';
			st.textContent =
				':root{--mh-bg:#14181f;--mh-card:#1b2029;--mh-border:#2b323d;--mh-text:#dde3ec;' +
				'--mh-muted:#8b96a7;--mh-accent:#4d94f0;--mh-pre-bg:#0f1217;--mh-pre-fg:#cfd6e0;' +
				'--mh-card-core:#2f80ed;--mh-card-core2:#56b8ff;--mh-card-ui:#8b5cf6;--mh-card-ui2:#c084fc;' +
				'--mh-card-console:#d97706;--mh-card-console2:#f4b942;--mh-page-glow:rgba(47,128,237,.08);' +
				'--mh-empty-art:url("data:image/svg+xml,%3Csvg xmlns=\'http://www.w3.org/2000/svg\' viewBox=\'0 0 120 88\'%3E%3Crect x=\'20\' y=\'8\' width=\'58\' height=\'68\' rx=\'10\' fill=\'%231c2530\' stroke=\'%2335526e\' stroke-width=\'2\'/%3E%3Crect x=\'32\' y=\'24\' width=\'34\' height=\'4\' rx=\'2\' fill=\'%234f7fa8\'/%3E%3Crect x=\'32\' y=\'35\' width=\'26\' height=\'4\' rx=\'2\' fill=\'%2335526e\'/%3E%3Crect x=\'32\' y=\'46\' width=\'30\' height=\'4\' rx=\'2\' fill=\'%2335526e\'/%3E%3Ccircle cx=\'86\' cy=\'62\' r=\'19\' fill=\'%2314181f\' stroke=\'%234d94f0\' stroke-width=\'3\'/%3E%3Cpath d=\'M86 51v12l8 5\' fill=\'none\' stroke=\'%234d94f0\' stroke-width=\'3\' stroke-linecap=\'round\'/%3E%3C/svg%3E");' +
				'--mh-ok:#67C23A;--mh-ok-bg:rgba(103,194,58,.16);' +
				'--mh-idle:#909399;--mh-idle-bg:rgba(144,147,153,.16);' +
				'--mh-busy:#409EFF;--mh-busy-bg:rgba(64,158,255,.16);' +
				'--mh-err:#F56C6C;--mh-err-bg:rgba(245,108,108,.16);' +
				'--mh-warn:#E6A23C;--mh-warn-bg:rgba(230,162,60,.16);' +
				'--mh-btn-primary:#1b66bd;--mh-btn-start:#1b66bd;--mh-btn-stop:#c03f3d;--mh-btn-fg:#ffffff;' +
				'--mh-btn-core-1:#1b66bd;--mh-btn-core-2:#155fa8;' +
				'--mh-btn-ui-1:#6b3fc0;--mh-btn-ui-2:#5a32a8;' +
				'--mh-btn-console-1:#9a5f00;--mh-btn-console-2:#7d4a00;' +
				'--mh-iframe-bg:#0d1014;}' +
				':root[data-mh-theme="light"]{--mh-bg:#f4f6f9;--mh-card:#ffffff;--mh-border:#e5eaf0;' +
				'--mh-text:#1f2937;--mh-muted:#6b7280;--mh-accent:#1b66bd;--mh-pre-bg:#f7f8fa;' +
				'--mh-card-core:#2f80ed;--mh-card-core2:#56b8ff;--mh-card-ui:#8b5cf6;--mh-card-ui2:#c084fc;' +
				'--mh-card-console:#d97706;--mh-card-console2:#f4b942;--mh-page-glow:rgba(47,128,237,.08);' +
				'--mh-empty-art:url("data:image/svg+xml,%3Csvg xmlns=\'http://www.w3.org/2000/svg\' viewBox=\'0 0 120 88\'%3E%3Crect x=\'20\' y=\'8\' width=\'58\' height=\'68\' rx=\'10\' fill=\'%23eaf3ff\' stroke=\'%2393c5fd\' stroke-width=\'2\'/%3E%3Crect x=\'32\' y=\'24\' width=\'34\' height=\'4\' rx=\'2\' fill=\'%2360a5fa\'/%3E%3Crect x=\'32\' y=\'35\' width=\'26\' height=\'4\' rx=\'2\' fill=\'%2393c5fd\'/%3E%3Crect x=\'32\' y=\'46\' width=\'30\' height=\'4\' rx=\'2\' fill=\'%2393c5fd\'/%3E%3Ccircle cx=\'86\' cy=\'62\' r=\'19\' fill=\'%23ffffff\' stroke=\'%232f80ed\' stroke-width=\'3\'/%3E%3Cpath d=\'M86 51v12l8 5\' fill=\'none\' stroke=\'%232f80ed\' stroke-width=\'3\' stroke-linecap=\'round\'/%3E%3C/svg%3E");' +
				'--mh-ok:#2c7a1c;--mh-ok-bg:#f0f9eb;' +
				'--mh-idle:#5a6470;--mh-idle-bg:#f4f4f5;' +
				'--mh-busy:#1b66bd;--mh-busy-bg:#ecf5ff;' +
				'--mh-err:#c03f3d;--mh-err-bg:#fef0f0;' +
				'--mh-warn:#9a5f00;--mh-warn-bg:#fdf6ec;' +
				'--mh-pre-fg:#24292f;--mh-iframe-bg:#ffffff;}';
			(document.head || document.documentElement).appendChild(st);
		}
		if (!document.getElementById('mh-shared-css')) {
			var shared = document.createElement('style');
			shared.id = 'mh-shared-css';
			shared.textContent =
				'.mh-column{flex:1 1 auto;min-height:0;display:flex;flex-direction:column;}' +
				'.mh-iframe{display:block;width:100%;flex:1 1 auto;min-height:320px;border:0;background:var(--mh-iframe-bg);}' +
				'.mh-hint-box{display:none;padding:28px 32px;line-height:1.9;}' +
				'.mh-hint-box.is-open{display:block;}' +
				'.mh-hint-box h3{margin:0 0 6px;}' +
				'.mh-hint-box h3.mh-hint-plain{margin:0;font-weight:400;}' +
				'.mh-conn-tests{display:flex;align-items:center;gap:8px;}' +
				'#tabmenu{position:relative;}' +
				'#tabmenu ul.tabs > li.mh-conn-tests{position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);flex:0 0 auto;margin:0;padding:0;border:0;background:transparent;display:flex;align-items:center;z-index:1;}' +
				'#tabmenu ul.tabs > li.mh-conn-tests:hover{border-bottom-color:transparent;background:transparent;cursor:default;}' +
				'.mh-conn-card{position:relative;display:flex;align-items:center;justify-content:flex-start;gap:8px;min-width:154px;height:44px;padding:5px 11px 5px 8px;border:1px solid var(--mh-border);border-radius:11px;background:var(--mh-card);color:var(--mh-text);font:inherit;text-align:center;cursor:pointer;box-shadow:0 2px 6px rgba(0,0,0,.05);transition:border-color .15s ease,box-shadow .15s ease,transform .15s ease;}' +
				'.mh-conn-card:hover{border-color:var(--mh-accent);box-shadow:0 3px 10px rgba(0,0,0,.08);}' +
				'.mh-conn-card:active{transform:translateY(1px);}' +
				'.mh-conn-card:focus-visible{outline:2px solid var(--mh-accent);outline-offset:2px;}' +
				'.mh-conn-ico{display:inline-flex;align-items:center;justify-content:center;flex:0 0 28px;width:28px;height:28px;}' +
				'.mh-conn-ico svg{display:block;width:26px;height:26px;}' +
				'.mh-conn-txt{position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);display:flex;flex-direction:column;align-items:center;gap:1px;min-width:0;line-height:1.2;white-space:nowrap;text-align:center;}' +
				'.mh-conn-label{font-size:11.5px;font-weight:600;color:var(--mh-muted);letter-spacing:.01em;}' +
				'.mh-conn-state{font-size:13px;font-weight:700;font-variant-numeric:tabular-nums;color:var(--mh-warn);}' +
				'.mh-conn-card[data-state="busy"] .mh-conn-state{color:var(--mh-busy);font-weight:600;}' +
				'.mh-conn-card[data-state="ok"] .mh-conn-state{color:var(--mh-ok);}' +
				'.mh-conn-card[data-state="err"] .mh-conn-state{color:var(--mh-err);}' +
				'@media (max-width:1320px){#tabmenu ul.tabs{flex-wrap:wrap;row-gap:0;}#tabmenu ul.tabs > li.mh-conn-tests{position:static;left:auto;top:auto;transform:none;flex:0 0 100%;width:100%;box-sizing:border-box;justify-content:center;margin:0;padding:4px 0 8px;}}' +
				'@media (max-width:600px){.mh-conn-tests{gap:6px;}.mh-conn-card{flex:1 1 0;min-width:0;gap:5px;padding:4px 5px 4px 3px;height:42px;}.mh-conn-ico{flex-basis:20px;width:20px;height:20px;}.mh-conn-ico svg{width:20px;height:20px;}.mh-conn-label{font-size:9.5px;}.mh-conn-state{font-size:11px;}}' +
				'@media (max-width:380px){.mh-conn-card{gap:4px;padding:4px 4px 4px 2px;}.mh-conn-ico{flex-basis:18px;width:18px;height:18px;}.mh-conn-ico svg{width:18px;height:18px;}.mh-conn-label{font-size:9px;}.mh-conn-state{font-size:10.5px;}}' +
				'.mh-muted{color:var(--mh-muted);}';
			(document.head || document.documentElement).appendChild(shared);
		}
		this._mhFrames = this._mhFrames || [];
		var repaint = function () {
			document.documentElement.setAttribute('data-mh-theme', self.themeNow());
			for (var i = 0; i < self._mhFrames.length; i++) self._mhFrames[i]();
		};
		repaint();
		if (this._mhThemeHooked) return;
		this._mhThemeHooked = true;
		// Argon 切明暗 = 改 <html data-argon-mode> ⇒ 盯着它，跟着变（不用刷新）
		var mo = new MutationObserver(repaint);
		themeMo = mo;
		mo.observe(document.documentElement, { attributes: true, attributeFilter: ['data-argon-mode'] });
		if (window.matchMedia) {
			var q = window.matchMedia('(prefers-color-scheme: dark)');
			var onq = function () { repaint(); };
			themeQ = q;
			themeOnQ = onq;
			if (q.addEventListener) q.addEventListener('change', onq);
			else if (q.addListener) q.addListener(onq);
		}
		// LuCI 是 SPA：切页不一定销毁 window，但真实离开/刷新会触发 pagehide。
		// 非 bfcache 离开时断开观察器和监听；bfcache 恢复时保持监听，避免返回后主题失效。
		if (window.addEventListener && !window.__mhThemePageHide) {
			window.__mhThemePageHide = function (ev) {
				if (ev && ev.persisted) return;
				if (themeMo) { themeMo.disconnect(); themeMo = null; }
				if (themeQ && themeOnQ) {
					if (themeQ.removeEventListener) themeQ.removeEventListener('change', themeOnQ);
					else if (themeQ.removeListener) themeQ.removeListener(themeOnQ);
				}
				themeQ = null;
				themeOnQ = null;
				if (window.__mhFillApply) {
					window.removeEventListener('resize', window.__mhFillApply);
					window.__mhFillApply = null;
				}
				if (window.visualViewport && window.__mhFillVVApply) {
					window.visualViewport.removeEventListener('resize', window.__mhFillVVApply);
					window.__mhFillVVApply = null;
				}
			};
			window.addEventListener('pagehide', window.__mhThemePageHide);
		}
	},

	// 子 iframe（配置工具里的生成器）跟着换 data-theme —— 生成器的浅色/深色就是这套
	frameTheme: function (frame) {
		if (!frame) return;
		var self = this;
		var put = function () {
			try {
				var d = frame.contentDocument;
				if (!d || !d.documentElement) return;
				var now = self.themeNow();
				d.documentElement.setAttribute('data-theme', now);
				// 注意：生成器底部那条「就绪」在它的 style.css 里用 --header（浅色下也是深蓝）；新 kit 已改成
				// 跟随主题，但老 kit 还在各台机器上跑（工具升级还会从 CF 拉回来）⇒ 这里补一刀，跟 kit 版本无关。
				var st = d.getElementById('mh-frame-theme');
				if (!st) {
					st = d.createElement('style');
					st.id = 'mh-frame-theme';
					(d.head || d.documentElement).appendChild(st);
				}
				st.textContent = now === 'light'
					? '[data-theme="light"] .statusbar{background:#eef2f7!important;color:#475569!important}' +
					  '[data-theme="light"] .status-right{color:#64748b!important}'
					: '';
			} catch (e) { /* 跨源就当没这回事 */ }
		};
		put();
		frame.addEventListener('load', put);
		// 一页只有一个 iframe —— 直接替换，不要 push（重渲染时旧框已丢弃，
		// 留着只会在每次切主题时对它做无用功）
		this._mhFrames = [put];
	}
});
