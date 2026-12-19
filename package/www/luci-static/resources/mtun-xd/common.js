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
		return root;
	},

	fill: function (node) {

		var apply = function () {
			var f = document.querySelector('#maincontent footer');
			var fh = f ? f.getBoundingClientRect().height : 0;
			// 注意：夹到 0 —— 页面滚下去之后 top 是负的，不夹的话每 resize 一次高度就多长一截。
			var top = Math.max(0, node.getBoundingClientRect().top);
			var h = Math.max(200, Math.floor(window.innerHeight - top - fh));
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
