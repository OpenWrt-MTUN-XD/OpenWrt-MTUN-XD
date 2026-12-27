/*!
 * iStoreOS-Mihomo-config 生成器 — 应用状态
 *
 * 只管数据与规则，不碰 DOM（那是 ui.js 的事）。
 *
 * 注意：什么都不持久化，每次打开都是干净的出厂默认（defaultState），上次填的模式 / 端口 /
 * DNS / 自定义规则一概不带过来；STORAGE_KEY 现在只用来删老访客浏览器里的旧存档。
 * 登录相关的缓存（面板密码 / 工具密码 / 写盘口端口）另算，不在这个文件里。
 */
(function (root) {
  'use strict';

  var MH = (root.MH = root.MH || {});

  // MTUN-XD 唯一版本号（SemVer，带 v 供界面与 tag 使用）；配置工具随套件发布，不再单独设版本。
  var APP_VERSION = 'v1.2.3';
  /** 老版本的设置存档键 —— 打开时清一次，让老访客也别留着上次那份。 */
  var STORAGE_KEY = 'mihomo-config-web:settings:v1';

  // 界面上的「规则方案」下拉就是遍历这个表生成的，顺序即显示顺序。
  // 第三档 global 已砍掉：它覆盖的「全部流量走代理」在精准分流里就能做到。
  var MODES = {
    split: { id: 'split', label: '精准分流' },
    oneip: { id: 'oneip', label: '内网控制' }
  };

  function defaultState() {
    return {
      mode: 'split',
      nodes: [],
      // 自定义规则：一条 = { target: 域名/IP, actions: [节点名... | 'DIRECT'] }；
      // `type: 'geosite'` 时 target 是 GeoSite 分类（常用 AI = category-ai-!cn），生成
      // `GEOSITE,<分类>,<出口>`。一个节点 = 直接走它，多个 = 生成负载均衡组（智能选择 /
      // 默认出口已占用的节点不出现在出口选项里）。旧形态 { target, action } 仍兼容。
      customRules: [],

      secret: '123456',
      port: 9090,
      // 面板监听地址。默认只监听本机 —— 不预置任何私网地址（各家网关网段都不一样），
      // 想内网进面板就填自己的网关。
      controllerListen: MH.DEFAULT_LISTEN,
      // DNS 模式：勾选框是「使用 redir-host」，默认不勾 = fake-ip。
      // 键从 fakeIp 翻成 redirHost，跟界面上的控件一一对应（勾了就是 true）。
      redirHost: MH.DEFAULT_REDIR_HOST,

      stack: 'mips',
      ipv6: true,
      // 单栈 IPv6 走节点出口：默认关；开着时 TUN 才分配 IPv6 并接管 IPv6 默认路由。
      ipv6ViaNode: false,
      webrtc: true,
      // 广告拦截：勾上就加 217heidai 的 rule-provider + 一条 RULE-SET（默认**不勾**）
      // 默认关：一份 24 万条的规则集对路由器内存/启动时间都有成本，需要的人自己勾。
      adBlock: false,
      // 智能选择模式（生成 fallback 测速组并当默认出口），默认不勾：导进来两个以上节点时，
      // 第一个节点本来就是他要的出口，再自动套一层「哪台快走哪台」是替他做决定。
      autoSelect: false,
      // 「智能选择」测速组的成员黑名单：界面里被勾掉的节点名。这些节点只参与自定义规则，
      // 没被任何规则引用时生成配置时直接从 proxies 剔除。默认空数组 = 全部进组，生成结果
      // 与没这个功能时逐字一致（golden 基线不受影响）。
      autoSelectExclude: [],
      returnMode: false,
      // 全局代理：精准分流里「全部流量走代理」的勾选框（默认不勾）。
      // 与回国模式互斥 —— 一个说"全走代理"，一个说"国内走代理、国外直连"。
      globalProxy: false,
      defaultNode: '',
      // 打开「智能选择」前用户手选的默认出口：关掉开关时还原，避免出口跳回第一个节点
      defaultNodeMemory: '',
      // 本地出口：「国内出口」勾选后 GEOSITE,cn / GEOIP,CN 改走这个节点；默认不勾 = 国内直连。
      localExit: false,
      localExitNode: '',

      network: '192.168.100',
      startIp: '2',
      ipsPerNode: '1',
      oneipReturnMode: false,
      oneipMainland: false,
      anydesk: false,
      tg: false,

      theme: '',

      // ── 进阶参数 ──
      // 默认值必须与 engines.js 里 SplitEngine 构造函数的默认值一一对应，否则「界面显示的
      // 默认」和「引擎实际用的默认」分家，build.test.mjs 的「buildConfig 与 golden 等价」会抓到。
      // 列表类直接引用引擎导出的出厂表；数字存字符串（走 bindInput 的 el.value，与 ipsPerNode 一致）。
      // 注意：adBlock 出厂不勾，与引擎构造函数里的默认（false）一致。
      logLevel: 'info',
      unifiedDelay: true,
      tcpConcurrent: true,
      // UOT（UDP over TCP）开关：默认关；需要规避 SS 节点原始 UDP 丢包/限速且服务端支持 UOT 时再开启。
      // Mihomo 里只有 SS 有 udp-over-tcp 配置项；
      // VMess/VLESS/Trojan 等本身支持 UOT，无需该字段。打开后所有 type: ss 节点输出
      // udp-over-tcp: true；YAML 里已带的字段不动。
      ssUot: false,
      // 两个调度策略开关（各自只管自己那类组）：autoRoundRobin → 「智能选择」组，
      // lbRoundRobin → 自定义规则生成的「负载均衡」组。勾上 = round-robin（按连接轮流），
      // 默认 consistent-hashing（同站固定出口）；只建议在「同组同 IP 出口」时勾。
      autoRoundRobin: false,
      lbRoundRobin: false,
      keepAliveIdle: '60',
      findProcessMode: 'off',

      autoRoute: true,
      autoRedirect: true,
      autoDetectInterface: true,
      strictRoute: true,
      mtu: '1500',
      dnsHijack: ['any:53', 'tcp://any:53'],

      dnsListen: MH.DNS_DEFAULTS.listen,
      dnsDefaultNs: MH.DNS_DEFAULTS.defaultNs.slice(),
      dnsNameserver: MH.DNS_DEFAULTS.nameserver.slice(),
      dnsProxyServerNs: MH.DNS_DEFAULTS.proxyNs.slice(),
      dnsDirectNs: MH.DNS_DEFAULTS.directNs.slice(),
      dnsPolicyCn: MH.DNS_DEFAULTS.policyCn.slice(),
      dnsPolicyGeo: MH.DNS_DEFAULTS.policyGeo.slice(),

      snifferEnable: true,
      snifferHttpPorts: MH.SNIFFER_DEFAULTS.http.slice(),
      snifferTlsPorts: MH.SNIFFER_DEFAULTS.tls.slice(),
      snifferQuicPorts: MH.SNIFFER_DEFAULTS.quic.slice(),
      snifferSkipDomains: MH.SNIFFER_DEFAULTS.skip.slice()
    };
  }

  /**
   * 节点的「凭据指纹」 —— 与 parsers.js 的去重键同一套规则：除 name 外的全部字段。
   * remarks 参与其中是有意的：同一台机器不同凭据的节点不能当成重复丢掉。
   */
  function nodeKey(node) {
    var stripped = {};
    for (var k in node) {
      if (!Object.prototype.hasOwnProperty.call(node, k)) continue;
      if (k === 'name') continue;
      stripped[k] = node[k];
    }
    return MH.stableJson(stripped);
  }

  /** 重复的节点名加 `(2)` `(3)` 后缀（引用节点的规则靠名字对上）。 */
  function dedupeNames(nodes) {
    return MH.dedupeNames(nodes);
  }

  /**
   * 追加导入：跨来源去重（同一节点贴两次不会变成两条），再统一重排名。
   * 返回真正新增的条数。
   */
  function addNodes(state, incoming) {
    var existing = Object.create(null);
    for (var i = 0; i < state.nodes.length; i++) {
      existing[nodeKey(state.nodes[i])] = true;
    }
    var added = 0;
    for (var j = 0; j < incoming.length; j++) {
      var key = nodeKey(incoming[j]);
      if (existing[key]) continue;
      existing[key] = true;
      state.nodes.push(incoming[j]);
      added += 1;
    }
    if (added) dedupeNames(state.nodes);
    return added;
  }

  /**
   * 宿主在部署时带进来的「监听地址」出厂值（LuCI「MTUN-XD → 配置工具」带 `?listen=`）。
   *
   * 注意：路由器那份默认就是 `127.0.0.1`，不再猜地址 —— 套件的 `expose on` 已把内核挂到
   * uhttpd 那个端口上，面板 / 配置工具 / API 全走 80 同源，不必再绑内网地址。
   * 注意：只给地址、不带端口，端口是旁边独立的「UI 端口」一格，产物由 engines.js 拼成
   * `external-controller: <地址>:<端口>`；带上 :9090 会生成 `1.2.3.4:9090:9090`，内核无法启动。
   * 注意：只在还是出厂值（MH.DEFAULT_LISTEN）时才贴，自己填过别的（0.0.0.0、别的网段）一律不动。
   */
  function applyListenHint(state, hint) {
    if (hint === undefined) hint = LISTEN_HINT;
    if (!hint) return;
    if (state.controllerListen && state.controllerListen !== MH.DEFAULT_LISTEN) return;
    state.controllerListen = hint;
  }

  /** 取 `?listen=` 的值（宿主带在查询串里的）；没有就是空串。 */
  function readListenHint() {
    var loc = root.location;
    if (!loc) return '';
    var m = /[?&]listen=([^&#]*)/.exec(String(loc.search || ''));
    if (!m) return '';
    var v = m[1];
    try { v = decodeURIComponent(v); } catch (e) { /* 原样用 */ }
    return MH.cleanListen ? MH.cleanListen(v) : v;
  }

  // 必须在加载时就抓下来（不能等 init）：secret.js / gate.js 读完 `?secret=` / `#tool=` 会调
  // history.replaceState 清理地址栏，抹完这个参数就没了。这里跟别的脚本一样顺序加载。
  var LISTEN_HINT = readListenHint();

  /**
   * 打开页面时调一次：不读存档，传进来的 state 就是 defaultState() 那份出厂默认，这里一个键
   * 都不覆盖（节点本来就不落盘，整份配置每次从零开始）；顺手删掉老访客浏览器里那份旧存档。
   * 唯一要贴的是宿主的部署时默认值（LuCI 带进来的 `?listen=`），它跟「上次的存档」无关。
   */
  function loadSettings(state) {
    try { root.localStorage.removeItem(STORAGE_KEY); } catch (e) { /* 隐私模式 / 被禁用，无所谓 */ }
    applyListenHint(state);
  }

  /**
   * 不同 TUN 栈的默认 MTU（静态经验值，不是链路探测）：
   * mips 用 1500（常规网络均衡值），其余栈维持 1400（保守值）。
   * 协议栈与实际链路 MTU 是两个维度，这只是「切栈时的顺手默认」，用户可按自己的 WAN 修改。
   */
  var TUN_MTU_DEFAULTS = { system: '1400', gvisor: '1400', mixed: '1400', mips: '1500' };

  function tunMtuDefault(stack) {
    return TUN_MTU_DEFAULTS[stack] || '1400';
  }

  /**
   * 切换 TUN 栈时同步 MTU：只有当前 MTU 还是旧栈的默认值（或空）才跟着换，
   * 用户手改过的 MTU 保留。界面与测试都走这一处，避免两边各写一套。
   */
  function switchTunStack(state, nextStack) {
    var prevStack = state.stack;
    if (prevStack === nextStack) return state;
    if (!state.mtu || String(state.mtu) === tunMtuDefault(prevStack)) {
      state.mtu = tunMtuDefault(nextStack);
    }
    state.stack = nextStack;
    return state;
  }

  /**
   * MTU / IPv6 建议 —— 只读提示，不修改 state。
   *
   * 网络环境来自只读的 GET ?net=1（apply.js 拿到后经 ui.setNetEnv 刷新）；拿不到时回退静态经验值：
   *   · WAN MTU 取 IPv4 / IPv6 默认路由设备 MTU 的最小值（只接受 1280–1500，否则视为未知）
   *   · 只用实际写入配置的节点判断外层 QUIC/UDP（与 SplitEngine._activeProxies() 同源；
   *     一机一IP 全部节点参与；识别失败时保守退回全部导入节点）
   *   · 外层 QUIC/UDP = 现有类型清单 + 规范化后的 net/network === quic；
   *     不拿 udp / udp-over-tcp / ip-version 改 MTU 分类
   *   · mips 且无 QUIC/UDP 外层：WAN 已知用 wan_mtu（1500 合法），未知用 1500；
   *     含 QUIC/UDP 外层或非 mips 栈：min(wan_mtu, 1400)，未知用 1400
   *   · IPv6：WAN 未知沿用旧静态建议；WAN 有 IPv6 仍推荐普通双栈；WAN 无 IPv6 时只提示
   *     「关闭当前开着的普通双栈」，关闭 / 单栈 IPv6 走节点都不提示；一机一IP 恒关 IPv6，不提示
   * 总门禁：state.nodes 不存在或长度 0 → 没有可判断的配置前提；不读 netEnv、不推算 MTU，
   * mtuAdvice / ipv6Advice 直接返回空建议对象，configAdviceParts 返回 []。
   * 只有「实际设置 ≠ 建议」时才给出非空文案 —— 默认配置相符时状态栏不出现任何噪音。
   */
  var MTU_TUNNEL_TYPES = [
    'hysteria', 'hysteria2', 'tuic', 'wireguard', 'shadowquic', 'masque',
    'openvpn', 'tailscale', 'zerotier', 'easytier'
  ];
  var WAN_MTU_MIN = 1280;
  var WAN_MTU_MAX = 1500;

  /** GET ?net=1 的 wan_mtu；非数字 / 超出 1280–1500 一律当作未知。 */
  function normalizeWanMtu(value) {
    if (value == null || value === '') return null;
    var n = Number(value);
    if (!isFinite(n)) return null;
    n = Math.round(n);
    return (n >= WAN_MTU_MIN && n <= WAN_MTU_MAX) ? n : null;
  }

  /** 规范化节点的 net / network 传输名（兼容 vmess/vless 的 net 与渲染后的 network）。 */
  function normalizedNodeNet(node) {
    var a = node && node.network;
    var b = node && node.net;
    return String(a == null ? '' : a).trim().toLowerCase() === 'quic'
      || String(b == null ? '' : b).trim().toLowerCase() === 'quic';
  }

  /** 建议总门禁：没有导入节点 = 没有可判断的配置前提。 */
  function hasAdviceNodes(state) {
    return !!(state && Array.isArray(state.nodes) && state.nodes.length);
  }

  function mtuAdvice(state, netEnv, activeNodes) {
    if (!hasAdviceNodes(state)) {
      return {
        recommended: null, current: null, mismatch: false,
        tunnelTypes: [], quicNet: 0, hasQuicOuter: false, wanMtu: null,
        action: '', detail: '', text: ''
      };
    }
    var st = String((state && state.stack) || 'mips');
    if (['mips', 'mixed', 'system', 'gvisor'].indexOf(st) === -1) st = 'mips';
    // UI 传入的是生成 YAML 里的 proxies（真正写入配置的节点）；未传 / 识别失败时保守用全部导入节点。
    var nodes = Array.isArray(activeNodes) ? activeNodes : ((state && state.nodes) || []);
    var tunnelTypes = [];
    var quicNet = 0;
    for (var i = 0; i < nodes.length; i++) {
      var node = nodes[i];
      var t = String((node && node.type) || '').trim().toLowerCase();
      if (MTU_TUNNEL_TYPES.indexOf(t) !== -1 && tunnelTypes.indexOf(t) === -1) tunnelTypes.push(t);
      if (normalizedNodeNet(node)) quicNet++;
    }
    var hasQuicOuter = tunnelTypes.length > 0 || quicNet > 0;
    var wanMtu = normalizeWanMtu(netEnv && netEnv.wan_mtu);
    var recommended;
    if (wanMtu != null) {
      recommended = (st === 'mips' && !hasQuicOuter) ? wanMtu : Math.min(wanMtu, 1400);
    } else {
      recommended = (st === 'mips' && !hasQuicOuter) ? 1500 : 1400;
    }
    var n = parseInt(state && state.mtu, 10);
    var current = isFinite(n) ? n : null;
    var mismatch = current !== recommended;
    var text = '';
    var action = '';
    var detail = '';
    if (mismatch) {
      var reason;
      if (wanMtu != null && recommended === wanMtu) reason = 'WAN 接口 MTU ' + wanMtu;
      else if (hasQuicOuter) reason = 'QUIC/UDP 节点兼容优先';
      else if (st === 'mips') reason = 'WAN 未探测到，按常规值';
      else reason = '非 mips 栈保守值';
      action = '建议将 MTU 改为 ' + recommended;
      detail = '当前' + (current == null ? '未填' : ' ' + current) + '；' + reason;
      text = action + '，' + detail;
    }
    return {
      recommended: recommended, current: current, mismatch: mismatch,
      tunnelTypes: tunnelTypes, quicNet: quicNet, hasQuicOuter: hasQuicOuter, wanMtu: wanMtu,
      action: action, detail: detail, text: text
    };
  }

  /** GET ?net=1 的 wan_ipv6；只在明确 true / false 时采用，其余（含请求失败）返回 null。 */
  function wanIpv6Of(netEnv) {
    var v = netEnv && netEnv.wan_ipv6;
    if (v === true || v === 1) return true;
    if (v === false || v === 0) return false;
    return null;
  }

  function ipv6Advice(state, netEnv) {
    if (!hasAdviceNodes(state)) {
      return { recommended: null, current: null, mismatch: false, action: '', detail: '', text: '' };
    }
    // 一机一IP 的引擎恒定关闭 IPv6（见 OneIPEngine.generate），不给 IPv6 建议
    if (state && state.mode === 'oneip') {
      return { recommended: { ipv6: false, ipv6ViaNode: false }, current: null, mismatch: false, text: '', action: '', detail: '' };
    }
    var ipv6 = !!(state && state.ipv6);
    var viaNode = !!(state && state.ipv6ViaNode);
    var wanV6 = wanIpv6Of(netEnv);
    var text = '';
    var action = '';
    var detail = '';
    var recommended;
    if (wanV6 === false) {
      // WAN 无 IPv6：不劝开；只提醒关掉「普通双栈」。关闭、或明确单栈走节点，都视为已选好方案。
      if (ipv6 && !viaNode) {
        action = '建议关闭 IPv6 或启用单栈 IPv6 走节点';
        detail = '当前开启';
      }
      recommended = (ipv6 && viaNode)
        ? { ipv6: true, ipv6ViaNode: true }
        : { ipv6: false, ipv6ViaNode: false };
    } else {
      // WAN 未知 / 有 IPv6：沿用原有双栈建议（WAN 未知时就是静态回退）
      if (!ipv6) {
        action = '建议开启 IPv6 双栈';
        detail = '当前关闭';
      } else if (viaNode) {
        action = '建议改用普通 IPv6 双栈';
        detail = '当前单栈 IPv6 走节点';
      }
      recommended = { ipv6: true, ipv6ViaNode: false };
    }
    if (action) text = action + '，' + detail;
    return {
      recommended: recommended,
      current: { ipv6: ipv6, ipv6ViaNode: viaNode },
      mismatch: !!text,
      action: action, detail: detail, text: text
    };
  }

  /**
   * 状态栏建议按「动作 + 状态/原因」拆开返回，供 UI 给后半段用不同颜色；
   * 全部相符返回空数组。
   */
  function configAdviceParts(state, netEnv, activeNodes) {
    if (!hasAdviceNodes(state)) return [];
    var items = [];
    var m = mtuAdvice(state, netEnv, activeNodes);
    if (m.mismatch) items.push({ action: m.action, detail: m.detail });
    var v = ipv6Advice(state, netEnv);
    if (v.mismatch) items.push({ action: v.action, detail: v.detail });
    return items;
  }

  /** 把两项建议合成状态栏的提示文案；全部相符返回空串。 */
  function configAdvice(state, netEnv, activeNodes) {
    return configAdviceParts(state, netEnv, activeNodes).map(function (p) {
      return p.action + '，' + p.detail;
    }).join('；');
  }

  MH.APP_VERSION = APP_VERSION;
  MH.MODES = MODES;
  MH.STORAGE_KEY = STORAGE_KEY;
  MH.defaultState = defaultState;
  /**
   * 把「一次粘进来的一串目标」拆成一条条：用户在自定义规则那格一次贴好几个域名，这里按
   * 换行、逗号、分号、空白（中英文标点都算）切开 —— 域名 / IP / CIDR 里不会出现这些。
   * 注意：单行 `<input>` 的 value 里换行早被浏览器吃掉了，所以 ui.js 那边还得在 `paste`
   * 事件里先用 clipboardData 拿原始文本。
   */
  function splitRuleTargets(text) {
    return String(text == null ? '' : text)
      .split(/[\s,;，；、]+/)
      .map(function (s) { return s.trim(); })
      .filter(function (s) { return s.length > 0; });
  }

  MH.nodeKey = nodeKey;
  MH.addNodes = addNodes;
  MH.splitRuleTargets = splitRuleTargets;
  MH.loadSettings = loadSettings;
  MH.tunMtuDefault = tunMtuDefault;
  MH.switchTunStack = switchTunStack;
  MH.mtuAdvice = mtuAdvice;
  MH.ipv6Advice = ipv6Advice;
  MH.configAdviceParts = configAdviceParts;
  MH.configAdvice = configAdvice;
  MH.applyListenHint = applyListenHint;
  MH.readListenHint = readListenHint;
})(typeof globalThis !== 'undefined' ? globalThis : this);
