/*!
 * iStoreOS-Mihomo-config 生成器 — 节点 → YAML
 *
 * 逐字段移植自 Python 版的 `_to_internal` / `proxy_to_yaml` / `_alpn_list` / `_kv_pairs` /
 * `_get_flag` / `_b64url_nopad`。字段顺序统一对齐 mihomo 官方文档（Meta-Docs），任意节点
 * 拿出来都能和文档示例逐行对上。
 * 注意：mihomo 对不认识的键既不报错也不告警，写错等于静默丢配置 —— 别凭直觉「顺手改对」。
 */
(function (root) {
  'use strict';

  var MH = (root.MH = root.MH || {});
  var yq = MH.yq, gScalar = MH.gScalar, gKey = MH.gKey;
  var pyStr = MH.pyStr, truthy = MH.truthy;
  var renderGeneric = MH.renderGeneric;
  var b64urlNopad = MH.b64urlNopad;

  // 节点 → YAML 渲染（ip-version 是所有出站通用的 BasicOption 字段，含 ssh）
  // mihomo 的出站都嵌了 BasicOption，因此都支持 ip-version。
  var IPVERSION_TYPES = ['ss', 'ssr', 'trojan', 'vmess', 'vless', 'hysteria2',
    'hysteria', 'tuic', 'wireguard', 'snell', 'http',
    'socks5', 'shadowtls', 'ssh', 'anytls'];

  /**
   * 内核实际接受的加密方式 —— 用 mihomo v1.19.35 `-t` 逐条枚举得出（33 个候选，22 通 11 拒）。
   * 内核**大小写敏感**：`AES-256-GCM` 也被拒成 `unknown method`，所以渲染前统一小写。
   * 名单外的一律由 ui.js 的 buildConfig 提前拦下，避免整份配置 test failed。
   */
  var SS_CIPHERS = ['aes-128-gcm', 'aes-192-gcm', 'aes-256-gcm',
    'aes-128-cfb', 'aes-192-cfb', 'aes-256-cfb',
    'aes-128-ctr', 'aes-192-ctr', 'aes-256-ctr',
    'aes-128-gcm-siv', 'aes-256-gcm-siv',
    'rc4-md5', 'chacha20', 'chacha20-ietf', 'xchacha20',
    'chacha20-ietf-poly1305', 'xchacha20-ietf-poly1305', 'chacha8-ietf-poly1305',
    'none',
    '2022-blake3-aes-128-gcm', '2022-blake3-aes-256-gcm', '2022-blake3-chacha20-poly1305'];
  // vmess 的 security 是另一套（内核报 unsupported security type），大写同样归一
  var VMESS_CIPHERS = ['auto', 'aes-128-gcm', 'chacha20-poly1305', 'none', 'zero'];

  // ssr 是第三套名单：比 ss 多 dummy，少了 gcm / poly1305 / 2022 系列；
  // obfs 与 protocol 也各有白名单，且内核全部大小写敏感（AES-256-CFB / PLAIN / ORIGIN 都拒）
  var SSR_CIPHERS = ['aes-128-cfb', 'aes-192-cfb', 'aes-256-cfb',
    'aes-128-ctr', 'aes-192-ctr', 'aes-256-ctr',
    'rc4-md5', 'chacha20', 'chacha20-ietf', 'xchacha20',
    'none', 'dummy'];
  var SSR_OBFS = ['plain', 'http_simple', 'http_post', 'random_head',
    'tls1.2_ticket_auth', 'tls1.2_ticket_fastauth'];
  var SSR_PROTOCOLS = ['origin', 'auth_sha1_v4', 'auth_aes128_md5',
    'auth_aes128_sha1', 'auth_chain_a', 'auth_chain_b'];

  // ss 插件名归一：内核只认 obfs / v2ray-plugin / gost-plugin / shadow-tls / restls / kcptun / jls
  var SS_PLUGIN_ALIAS = {
    'obfs-local': 'obfs', 'simple-obfs': 'obfs', 'obfs': 'obfs',
    'v2ray': 'v2ray-plugin', 'v2ray-plugin': 'v2ray-plugin',
    'gost': 'gost-plugin', 'gost-plugin': 'gost-plugin',
    'shadow-tls': 'shadow-tls', 'shadowtls': 'shadow-tls',
    'restls': 'restls', 'kcptun': 'kcptun', 'jls': 'jls'
  };
  var SS_PLUGIN_KEYS = {
    'obfs': { 'obfs': 'mode', 'obfs-host': 'host', 'mode': 'mode', 'host': 'host' },
    'v2ray-plugin': { 'obfs': 'mode', 'obfs-host': 'host', 'obfs-uri': 'path',
      'mode': 'mode', 'host': 'host', 'path': 'path', 'tls': 'tls', 'mux': 'mux',
      'headers': 'headers', 'v2ray-http-upgrade': 'v2ray-http-upgrade' },
    'gost-plugin': { 'obfs': 'mode', 'obfs-host': 'host', 'mode': 'mode', 'host': 'host',
      'path': 'path', 'tls': 'tls', 'mux': 'mux', 'headers': 'headers' },
    'shadow-tls': { 'host': 'host', 'password': 'password', 'version': 'version', 'alpn': 'alpn' },
    'restls': { 'host': 'host', 'password': 'password', 'version-hint': 'version-hint',
      'restls-script': 'restls-script', 'skip-cert-verify': 'skip-cert-verify',
      'fingerprint': 'fingerprint', 'name-cert-verify': 'name-cert-verify' },
    'jls': { 'host': 'host', 'username': 'username', 'password': 'password', 'alpn': 'alpn' }
  };

  /**
   * ss 插件归一：名字走别名表、键名走映射表，`mode` 统一小写（内核大小写敏感）。
   * 返回 { name, opts: [[k, v], ...] }。ui.js 的生成前断言也调它，避免两张表漂移。
   */
  function ssPluginInfo(plugin, opts) {
    var raw = String(plugin == null ? '' : plugin).trim().toLowerCase();
    var name = raw ? (SS_PLUGIN_ALIAS[raw] || raw) : '';
    var pmap = SS_PLUGIN_KEYS[name] || null;
    var out = [], seen = {};
    if (opts && typeof opts === 'object') {
      for (var k in opts) {
        if (!Object.prototype.hasOwnProperty.call(opts, k)) continue;
        var dst = pmap ? pmap[String(k).toLowerCase()] : k;
        if (pmap && !dst) continue;
        if (seen[dst]) continue;
        seen[dst] = true;
        var val = opts[k];
        if (dst === 'mode') val = String(val).trim().toLowerCase();
        out.push([dst, val]);
      }
    }
    return { name: name, opts: out };
  }

  /** 取归一后的插件选项值（没有就返回空串）。 */
  function ssOpt(info, key) {
    if (!info) return '';
    for (var i = 0; i < info.opts.length; i++) {
      if (info.opts[i][0] === key) return info.opts[i][1];
    }
    return '';
  }

  function has(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }

  /**
   * UTF-8 字节长度 —— 有些字段内核按**字节**限长（snell 的 userkey 是 255 字节），
   * `String.length` 数的是 UTF-16 码元，中文会被低估，所以单独算一遍。
   */
  function utf8Bytes(s) {
    s = String(s == null ? '' : s);
    var n = 0;
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      if (c < 0x80) n += 1;
      else if (c < 0x800) n += 2;
      else if (c >= 0xd800 && c <= 0xdbff) { n += 4; i++; }
      else n += 3;
    }
    return n;
  }

  /**
   * 证书固定指纹（`fingerprint`）的清洗 —— 必须是 SHA-256。
   *
   * 注意：mihomo 的 `ca.NewFingerprintVerifier`（v1.19.32 源码）去掉冒号后按 hex 解，长度不是
   * 32 字节就直接报错、整份配置拒载 —— 截断的 `pinSHA256=deadbeef` 能让整台机器无法启动。
   * 所以合法（64 位 hex，允许带冒号）就输出规范化的 hex，不合法就这一条不写（节点保留，只是
   * 不做证书固定）；别把它跟 `client-fingerprint`（uTLS 浏览器指纹）搞混。
   */
  function certFingerprint(v) {
    var s = String(v == null ? '' : v).trim();
    if (!s) return '';
    // 两种来源：Clash 的 64 位 hex，或 hysteria2 链接里的 base64（pinSHA256）
    if (!/^[0-9a-fA-F]{64}$/.test(s.replace(/:/g, ''))) {
      var m = /^[A-Za-z0-9+/]{43}=?$|^[A-Za-z0-9_-]{43}$/.test(s) ? b64ToHex(s) : '';
      if (m) return m;
    }
    var hex = s.replace(/:/g, '').replace(/^\s+|\s+$/g, '').toLowerCase();
    return /^[0-9a-f]{64}$/.test(hex) ? hex : '';
  }

  /** base64（标准或 url-safe，允许无 padding）→ 小写 hex；解不出 32 字节就返回空串。 */
  function b64ToHex(s) {
    try {
      var norm = String(s).replace(/-/g, '+').replace(/_/g, '/');
      while (norm.length % 4) norm += '=';
      var bin = root.atob ? root.atob(norm) : '';
      if (bin.length !== 32) return '';
      var out = '';
      for (var i = 0; i < bin.length; i++) {
        out += ('0' + bin.charCodeAt(i).toString(16)).slice(-2);
      }
      return out;
    } catch (e) {
      return '';
    }
  }

  function get(p, k, d) {
    return has(p, k) ? p[k] : d;
  }

  /** Python 的 `_alpn_list` —— alpn 在链接里是 "h2,h3" 串，在 Clash YAML 里是列表。 */
  function alpnList(v) {
    var items = Array.isArray(v) ? v : String(v).split(',');
    var out = [];
    for (var i = 0; i < items.length; i++) {
      var s = String(items[i]).trim();
      if (s) out.push(s);
    }
    return out;
  }

  /**
   * Python 的 `_kv_pairs` —— 把「键值表」归一成 [[k, v], ...]（http-opts.headers 用）。三种
   * 来源都要吃：Clash YAML 里是 dict，vmess 分享链接里可能是 dict 或 "Host: a.com|X-Foo: bar"
   * 这种串；空值返回空列表。
   */
  function kvPairs(v) {
    if (v !== null && typeof v === 'object' && !Array.isArray(v)) {
      var out = [];
      for (var k in v) {
        if (!Object.prototype.hasOwnProperty.call(v, k)) continue;
        out.push([String(k).trim(), String(v[k]).trim()]);   // 键值两边都 strip
      }
      return out;
    }
    var res = [];
    var parts = String(v == null ? '' : v).split(/[|\n]+/);
    for (var i = 0; i < parts.length; i++) {
      var part = parts[i];
      if (part.indexOf(':') !== -1) {
        var at = part.indexOf(':');
        var key = part.slice(0, at).trim();
        if (key) res.push([key, part.slice(at + 1).trim()]);
      }
    }
    return res;
  }

  /**
   * Python 的 `_get_flag` —— 同一个布尔设置在不同来源里的键名不一样：链接解析出来是
   * allow_insecure / skip_cert_verify，Clash YAML 里是 skip-cert-verify；只认一个名字就会
   * 静默丢掉另一个来源的设置。
   */
  function getFlag(p) {
    for (var i = 1; i < arguments.length; i++) {
      if (truthy(p[arguments[i]])) return true;
    }
    return false;
  }

  /** Python 的 `_has_ip_version` —— 渲染出来的行里是不是已经有 ip-version 了。 */
  function hasIpVersion(lines) {
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].replace(/^\s+/, '').indexOf('ip-version:') === 0) return true;
    }
    return false;
  }

  /**
   * Python 的 `_to_internal` —— 把「类解析器」那套键名归一（手写渲染分支认的名字）。
   * 订阅读进来的 YAML 节点用的是 mihomo 原生键（network / skip-cert-verify …），不归一就会
   * 出现「节点写着 network: ws，渲染成 network: tcp」这种静默丢配置。
   */
  function toInternal(p) {
    var q = MH.shallowCopy(p);
    if (!has(q, 'net') && has(q, 'network')) q.net = q.network;
    if (!has(q, 'fp') && has(q, 'client-fingerprint')) q.fp = q['client-fingerprint'];
    // 原生 YAML 的 vmess / vless 用 `servername`，链接解析器产出的是 `sni`
    if (!has(q, 'sni') && has(q, 'servername')) q.sni = q.servername;
    if (!has(q, 'allow_insecure') && has(q, 'skip-cert-verify')) q.allow_insecure = q['skip-cert-verify'];
    // hysteria / hysteria2 / tuic 三个分支读的是 insecure，不是 allow_insecure
    if (!has(q, 'insecure') && has(q, 'skip-cert-verify')) q.insecure = q['skip-cert-verify'];
    if (!has(q, 'private_key') && has(q, 'private-key')) q.private_key = q['private-key'];
    if (!has(q, 'public_key') && has(q, 'public-key')) q.public_key = q['public-key'];
    // vless 的 TLS 判定读的是 security（类解析器那套），原生 YAML 写的是 tls: true
    if (!has(q, 'security') && truthy(q.tls)) q.security = 'tls';

    var ro = q['reality-opts'];
    if (ro !== null && typeof ro === 'object' && !Array.isArray(ro)) {
      if (truthy(ro['public-key']) && !truthy(q.pbk)) q.pbk = ro['public-key'];
      if (truthy(ro['short-id']) && !truthy(q.sid)) q.sid = ro['short-id'];
      if (truthy(ro['support-x25519mlkem768']) && !truthy(q.spx)) q.spx = 'true';
    }
    if (truthy(q.pbk)) q.pbk = b64urlNopad(q.pbk);

    // 原生 ws-opts / grpc-opts 是嵌套的，渲染分支读的是扁平键
    var ws = q['ws-opts'];
    if (ws !== null && typeof ws === 'object' && !Array.isArray(ws)) {
      if (truthy(ws.path) && !truthy(q.path)) q.path = ws.path;
      var WSK = ['max-early-data', 'early-data-header-name',
        'v2ray-http-upgrade', 'v2ray-http-upgrade-fast-open'];
      for (var wk = 0; wk < WSK.length; wk++) {
        var wu = WSK[wk].replace(/-/g, '_');
        if (!has(q, wu) && has(ws, WSK[wk])) q[wu] = ws[WSK[wk]];
      }
      var hdrs = ws.headers || {};
      if (hdrs !== null && typeof hdrs === 'object' && !Array.isArray(hdrs) &&
        !truthy(q.host)) {
        // 两种大小写都见过：官方示例是 `Host`，有些订阅写 `host`
        if (truthy(hdrs.Host)) q.host = hdrs.Host;
        else if (truthy(hdrs.host)) q.host = hdrs.host;
      }
    }
    // vless 还有另一个老写法：顶层的 `ws-headers`（map[string]string）
    var wsh = q['ws-headers'];
    if (wsh !== null && typeof wsh === 'object' && !Array.isArray(wsh) && !truthy(q.host)) {
      if (truthy(wsh.Host)) q.host = wsh.Host;
      else if (truthy(wsh.host)) q.host = wsh.host;
    }
    var gr = q['grpc-opts'];
    if (gr !== null && typeof gr === 'object' && !Array.isArray(gr) &&
      truthy(gr['grpc-service-name']) && !truthy(q.grpc_service)) {
      q.grpc_service = gr['grpc-service-name'];
    }

    // ── 原生 YAML 里剩下几个嵌套的 opts，渲染分支读的是扁平键 ──────────
    // 不拆开的话订阅里这些设置会被静默丢掉（mihomo 对不认识的键不报错）。
    var so = q['ss-opts'];
    if (so !== null && typeof so === 'object' && !Array.isArray(so)) {
      if (!has(q, 'ss_method') && truthy(so.method)) q.ss_method = so.method;
      if (!has(q, 'ss_password') && truthy(so.password)) q.ss_password = so.password;
    }
    // vmess 的 h2-opts（host 是 []string）
    var h2o = q['h2-opts'];
    if (h2o !== null && typeof h2o === 'object' && !Array.isArray(h2o)) {
      if (!truthy(q.h2_host) && truthy(h2o.host)) {
        q.h2_host = Array.isArray(h2o.host) ? h2o.host.join(',') : h2o.host;
      }
      if (!truthy(q.h2_path) && truthy(h2o.path)) q.h2_path = h2o.path;
    }
    // vmess 的 http-opts
    var ho = q['http-opts'];
    if (ho !== null && typeof ho === 'object' && !Array.isArray(ho)) {
      if (!truthy(q.http_method) && truthy(ho.method)) q.http_method = ho.method;
      if (!truthy(q.path) && truthy(ho.path)) {
        q.path = Array.isArray(ho.path) ? ho.path[0] : ho.path;
      }
      if (!truthy(q.http_headers) && truthy(ho.headers)) q.http_headers = ho.headers;
    }
    // vless 的 xhttp-opts
    var xo = q['xhttp-opts'];
    if (xo !== null && typeof xo === 'object' && !Array.isArray(xo)) {
      if (!truthy(q.xhttp_path) && truthy(xo.path)) q.xhttp_path = xo.path;
      if (!truthy(q.xhttp_host) && truthy(xo.host)) q.xhttp_host = xo.host;
      if (!truthy(q.xhttp_max_receive_buffer_per_stream) && truthy(xo['max-receive-buffer-per-stream'])) {
        q.xhttp_max_receive_buffer_per_stream = xo['max-receive-buffer-per-stream'];
      }
      if (!truthy(q.xhttp_mode) && truthy(xo.mode)) q.xhttp_mode = xo.mode;
    }

    // 剩下这些只有 Clash YAML 来源才有（链接解析器已经直接产出下划线名）；
    // 不归一的话手写分支读不到，订阅里带的设置就被静默丢掉。
    var KEBAB = [
      ['aid', 'alterId'],                       // vmess（原生 YAML 是 camelCase）
      ['allowed_ips', 'allowed-ips'],           // wireguard
      ['ip_stack', 'ip-stack'],                 // wireguard
      ['dialer_proxy', 'dialer-proxy'],         // 通用字段
      ['remote_dns_resolve', 'remote-dns-resolve'],
      ['name_cert_verify', 'name-cert-verify'], // hysteria / hysteria2（还有别的类型，先只给它们用）
      ['udp_over_tcp', 'udp-over-tcp'],         // ss
      ['udp_over_tcp_version', 'udp-over-tcp-version'],
      ['plugin_opts', 'plugin-opts'],           // ss（Clash YAML 里是 kebab-case）
      ['obfs_opts', 'obfs-opts'],               // snell
      ['obfsparam', 'obfs-param'],              // ssr
      ['protoparam', 'protocol-param'],         // ssr
      ['hop_interval', 'hop-interval'],         // hysteria2
      ['bbr_profile', 'bbr-profile'],           // hysteria2 / tuic
      ['obfs_password', 'obfs-password'],       // hysteria2
      ['auth_str', 'auth-str'],                 // hysteria
      ['fast_open', 'fast-open'],               // hysteria / tuic
      ['heartbeat', 'heartbeat-interval'],      // tuic
      ['disable_sni', 'disable-sni'],           // tuic
      ['reduce_rtt', 'reduce-rtt'],             // tuic
      ['request_timeout', 'request-timeout'],   // tuic
      ['udp_relay_mode', 'udp-relay-mode'],     // tuic
      ['congestion', 'congestion-controller'],  // tuic
      ['max_udp', 'max-udp-relay-packet-size'], // tuic
      ['udp_over_stream', 'udp-over-stream'],   // tuic
      ['psk', 'pre-shared-key'],                // wireguard（snell 本来就是 psk）
      ['amnezia', 'amnezia-wg-option'],
      ['interface_name', 'interface-name'],
      ['routing_mark', 'routing-mark'],
      ['packet_encoding', 'packet-encoding'],
      ['max_early_data', 'max-early-data'],
      ['early_data_header_name', 'early-data-header-name'],
      ['v2ray_http_upgrade', 'v2ray-http-upgrade'],
      ['v2ray_http_upgrade_fast_open', 'v2ray-http-upgrade-fast-open'],
      ['realm_opts', 'realm-opts'],
      ['handshake_timeout', 'handshake-timeout'],
      ['obfs_min_packet_size', 'obfs-min-packet-size'],
      ['obfs_max_packet_size', 'obfs-max-packet-size'],
      ['ech_opts', 'ech-opts'],
      ['tlsmirror_opts', 'tlsmirror-opts']
    ];
    for (var ki = 0; ki < KEBAB.length; ki++) {
      if (!has(q, KEBAB[ki][0]) && has(q, KEBAB[ki][1])) q[KEBAB[ki][0]] = q[KEBAB[ki][1]];
    }
    // persistent-keepalive：链接解析器产出的是 keepalive
    if (!has(q, 'keepalive') && has(q, 'persistent-keepalive')) q.keepalive = q['persistent-keepalive'];
    // TUIC v4 用 token（YAML 里通常不写 version）—— 渲染分支是按 version===4 判断的，
    // 不推断的话 token 会被当成"没有凭据"，写成 uuid:"" / password:""。
    if (q.type === 'tuic' && truthy(q.token) && !truthy(q.uuid) && !truthy(q.password) && !has(q, 'version')) {
      q.version = 4;
    }
    // ss 的密码在 YAML 里就叫 password，渲染分支读的也是它；udp-over-tcp 的布尔
    // 在 YAML 里可能是 true，直接照原样写出去即可。
    return q;
  }

  /** Python 的 `proxy_to_yaml(p, dual=True)` —— 返回行数组。 */
  function proxyToYaml(node, dual, forceUot) {
    if (dual === undefined) dual = true;
    var raw = node;                 // 通用透传要用原始字典：它按 mihomo 原生键输出
    var p = toInternal(node);       // 手写分支用归一后的
    var L = [];
    var I = function (level, text) { L.push(new Array(level * 2 + 1).join(' ') + text); };
    var t = p.type;

    // ── 官网可选字段的共享输出器（手写分支原先只覆盖最常见写法）───────────
    function isDict(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
    function pickD(obj, key) {
      var u = key.replace(/-/g, '_');
      return has(obj, u) ? obj[u] : obj[key];
    }
    function dictDump(obj, lv) {
      var ks = Object.keys(obj);
      for (var d = 0; d < ks.length; d++) {
        var k = ks[d], v = obj[k];
        if (v === null || v === undefined || v === '') continue;
        if (Array.isArray(v)) {
          var items = [];
          for (var a = 0; a < v.length; a++) {
            if (v[a] !== null && v[a] !== undefined && v[a] !== '') items.push(v[a]);
          }
          if (!items.length) continue;
          I(lv, k + ':');
          for (var b = 0; b < items.length; b++) I(lv + 1, '- ' + gScalar(items[b]));
        } else if (isDict(v)) {
          I(lv, k + ':');
          dictDump(v, lv + 1);
        } else if (typeof v === 'boolean') {
          I(lv, k + ': ' + (v ? 'true' : 'false'));
        } else {
          I(lv, k + ': ' + gScalar(v));
        }
      }
    }
    // 官网 transport.md：ws 的 max-early-data / early-data-header-name / v2ray-http-upgrade(-fast-open)
    function wsExtra(lv) {
      var me = pickD(p, 'max-early-data');
      if (truthy(me)) I(lv, 'max-early-data: ' + gScalar(me));
      var eh = pickD(p, 'early-data-header-name');
      if (truthy(eh)) I(lv, 'early-data-header-name: ' + yq(eh));
      if (truthy(pickD(p, 'v2ray-http-upgrade'))) I(lv, 'v2ray-http-upgrade: true');
      if (truthy(pickD(p, 'v2ray-http-upgrade-fast-open'))) I(lv, 'v2ray-http-upgrade-fast-open: true');
    }
    // 官网 transport.md：grpc 的 user-agent / ping-interval / 流数上限
    function grpcExtra(lv) {
      var gk = ['grpc-user-agent', 'ping-interval', 'max-connections', 'min-streams', 'max-streams'];
      for (var g = 0; g < gk.length; g++) {
        var gv = pickD(p, gk[g]);
        if (truthy(gv)) I(lv, gk[g] + ': ' + gScalar(gv));
      }
    }
    // 官网 tls.md：name-cert-verify / ech-opts / shadow-tls-opts / restls-opts / jls-opts / tlsmirror-opts
    function tlsExtra(lv) {
      var nc = pickD(p, 'name-cert-verify');
      if (truthy(nc)) I(lv, 'name-cert-verify: ' + gScalar(nc));
      var ex = ['ech-opts', 'shadow-tls-opts', 'restls-opts', 'jls-opts', 'tlsmirror-opts'];
      for (var e = 0; e < ex.length; e++) {
        var ev = pickD(p, ex[e]);
        if (!isDict(ev)) continue;
        I(lv, ex[e] + ':');
        dictDump(ev, lv + 1);
      }
    }
    // 官网 http-opts：method / path / headers（headers 值可以是列表）
    function httpOptsDump() {
      I(2, 'http-opts:');
      I(3, 'method: ' + gScalar(get(p, 'http_method', 'GET')));
      var pv = p.path;
      var plist = Array.isArray(pv) ? pv : [pv];
      if (!plist.length || !truthy(plist[0])) plist = ['/'];
      if (plist.length === 1) {
        I(3, 'path: ' + gScalar(plist[0]));
      } else {
        I(3, 'path:');
        for (var a = 0; a < plist.length; a++) I(4, '- ' + gScalar(plist[a]));
      }
      var hv = p.http_headers;
      if (isDict(hv)) {
        var hk = Object.keys(hv);
        var any = false;
        for (var b = 0; b < hk.length; b++) if (truthy(hv[hk[b]]) || Array.isArray(hv[hk[b]])) any = true;
        if (!any) return;
        I(3, 'headers:');
        for (var c = 0; c < hk.length; c++) {
          var v = hv[hk[c]];
          if (Array.isArray(v)) {
            I(4, gKey(hk[c]) + ':');
            for (var d = 0; d < v.length; d++) I(5, '- ' + gScalar(v[d]));
          } else if (truthy(v)) {
            I(4, gKey(hk[c]) + ': ' + gScalar(v));
          }
        }
        return;
      }
      var pairs = kvPairs(hv);
      if (!pairs.length) return;
      I(3, 'headers:');
      for (var e = 0; e < pairs.length; e++) I(4, gKey(pairs[e][0]) + ': ' + gScalar(pairs[e][1]));
    }
    // 官网 BasicOption：tfo / mptcp / interface-name / routing-mark / smux
    function commonExtra() {
      if (truthy(p.tfo)) I(2, 'tfo: true');
      if (truthy(p.mptcp)) I(2, 'mptcp: true');
      var inf = pickD(p, 'interface-name');
      if (truthy(inf)) I(2, 'interface-name: ' + yq(inf));
      var rm = pickD(p, 'routing-mark');
      if (truthy(rm)) I(2, 'routing-mark: ' + gScalar(rm));
      var s = p.smux;
      if (s === true) s = { enabled: true };
      if (!isDict(s)) return;
      var sk = ['enabled', 'protocol', 'max-connections', 'min-streams', 'max-streams',
        'padding', 'statistic', 'only-tcp', 'brutal-opts'];
      var any = false;
      for (var i = 0; i < sk.length; i++) {
        var sv = pickD(s, sk[i]);
        if (sv !== undefined && sv !== null && sv !== '') any = true;
      }
      if (!any) return;
      I(2, 'smux:');
      for (var j = 0; j < sk.length; j++) {
        var key = sk[j];
        var v = pickD(s, key);
        if (v === undefined || v === null || v === '') continue;
        if (key === 'brutal-opts') {
          if (isDict(v)) { I(3, 'brutal-opts:'); dictDump(v, 4); }
        } else if (typeof v === 'boolean' || v === 'true' || v === 'false') {
          I(3, key + ': ' + ((v === true || v === 'true') ? 'true' : 'false'));
        } else {
          I(3, key + ': ' + gScalar(v));
        }
      }
    }
    // wg 的 reserved：数字列表，或官网允许的字符串（WARP 常见 "U4An"）
    function wgReserved(v) {
      if (Array.isArray(v)) {
        var o = [];
        for (var i = 0; i < v.length; i++) {
          var n = Number(v[i]);
          if (isFinite(n) && n >= 0 && n <= 255) o.push(String(Math.floor(n)));
        }
        return o.length ? '[' + o.join(', ') + ']' : '';
      }
      var str = String(v).trim();
      if (!str) return '';
      if (/^[0-9]+(\s*,\s*[0-9]+)*$/.test(str)) {
        var o2 = [];
        var parts = str.split(',');
        for (var j = 0; j < parts.length; j++) {
          var m = Number(parts[j].trim());
          if (isFinite(m) && m >= 0 && m <= 255) o2.push(String(Math.floor(m)));
        }
        return o2.length ? '[' + o2.join(', ') + ']' : '';
      }
      return yq(str);
    }
    if (t === 'ss') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: ss');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      // 小写归一：内核 cipher 名大小写敏感，'AES-256-GCM' 会被拒成 unknown method
      I(2, 'cipher: ' + gScalar(String(get(p, 'method', get(p, 'cipher', 'aes-256-gcm'))).toLowerCase()));
      I(2, 'password: ' + yq(get(p, 'password', '')));
      I(2, 'udp: true');
      // udp-over-tcp / udp-over-tcp-version 统一放到节点最后输出（函数末尾）。
      var ssInfo = ssPluginInfo(p.plugin, p.plugin_opts);
      if (ssInfo.name) I(2, 'plugin: ' + gScalar(ssInfo.name));
      if (ssInfo.opts.length) {
        I(2, 'plugin-opts:');
        for (var pi = 0; pi < ssInfo.opts.length; pi++) {
          var pv = ssInfo.opts[pi][1], pv2;
          if (typeof pv === 'boolean') pv2 = pv ? 'true' : 'false';
          else if (typeof pv === 'number') pv2 = pyStr(pv);
          else if (pv === 'true' || pv === 'false') pv2 = pv;
          else if (/^\d+$/.test(String(pv))) pv2 = pv;
          else pv2 = yq(pv);
          I(3, gKey(ssInfo.opts[pi][0]) + ': ' + pv2);
        }
      }
      // tls / sni 不是 ss 的字段：ss 是明文流加密，压根没有 TLS 握手层 —— 写了 mihomo 不报错
      // 也不告警，纯装饰，还容易让人误以为这条节点做了 TLS。client-fingerprint 反而是真字段
      // （shadow-tls / v2ray-plugin 会用到）。
      var ssFp = p.client_fp || p['client-fingerprint'];
      if (truthy(ssFp)) I(2, 'client-fingerprint: ' + gScalar(ssFp));

    } else if (t === 'ssr') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: ssr');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      // 三套名单都跟 ss 不同，内核大小写敏感，这里统一小写并兜底
      I(2, 'cipher: ' + gScalar(String(get(p, 'method', get(p, 'cipher', 'aes-256-cfb')) || '').trim().toLowerCase() || 'aes-256-cfb'));
      I(2, 'password: ' + yq(get(p, 'password', '')));
      I(2, 'obfs: ' + gScalar(String(get(p, 'obfs', 'plain') || '').trim().toLowerCase() || 'plain'));
      I(2, 'protocol: ' + gScalar(String(get(p, 'protocol', 'origin') || '').trim().toLowerCase() || 'origin'));
      if (truthy(p.obfsparam)) I(2, 'obfs-param: ' + yq(p.obfsparam));
      if (truthy(p.protoparam)) I(2, 'protocol-param: ' + yq(p.protoparam));
      I(2, 'udp: true');

    } else if (t === 'trojan') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: trojan');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      I(2, 'password: ' + yq(get(p, 'password', '')));
      I(2, 'udp: true');
      var tlsSec = get(p, 'security', 'tls');
      if (truthy(tlsSec) && tlsSec !== 'none') {
        // mihomo 的 trojan 没有 tls / flow 字段（trojan 自带 TLS），写了会被静默忽略。
        if (truthy(p.sni)) I(2, 'sni: ' + yq(p.sni));
        if (truthy(p.alpn)) {
          I(2, 'alpn:');
          var tl = alpnList(p.alpn);
          for (var i1 = 0; i1 < tl.length; i1++) I(3, '- ' + gScalar(tl[i1]));
        }
        if (truthy(p.fp)) I(2, 'client-fingerprint: ' + gScalar(p.fp));
        // ⚠️ trojan 官网示例里 client-fingerprint 在**前**、fingerprint 在**后**，
        // 跟 vmess / vless 的顺序正好相反（官网自己这两处就不一致）。
        if (certFingerprint(p.fingerprint)) I(2, 'fingerprint: ' + gScalar(certFingerprint(p.fingerprint)));
        if (truthy(p.allow_insecure)) I(2, 'skip-cert-verify: true');
        tlsExtra(2);
        // 官方 trojan 模板：ss-opts 排在 reality-opts 之前
        if (truthy(p.ss_method)) {
          I(2, 'ss-opts:');
          I(3, 'enabled: true');
          I(3, 'method: ' + gScalar(p.ss_method));
          if (truthy(p.ss_password)) I(3, 'password: ' + yq(p.ss_password));
        }
        if (truthy(p.pbk)) {
          I(2, 'reality-opts:');
          I(3, 'public-key: ' + gScalar(p.pbk));
          if (truthy(p.sid)) I(3, 'short-id: ' + gScalar(p.sid));
          if (truthy(p.spx)) I(3, 'support-x25519mlkem768: ' + (String(p.spx).toLowerCase() === 'true' ? 'true' : 'false'));
        }
      }
      I(2, 'network: ' + gScalar(get(p, 'network', 'tcp')));
      if (p.network === 'ws') {
        I(2, 'ws-opts:');
        I(3, 'path: ' + yq(p.path || '/'));
        if (truthy(p.host)) { I(3, 'headers:'); I(4, 'Host: ' + gScalar(p.host)); }
        wsExtra(3);
      }
      if (p.network === 'grpc' && truthy(p.grpc_service)) {
        I(2, 'grpc-opts:');
        I(3, 'grpc-service-name: ' + yq(p.grpc_service));
        grpcExtra(3);
      }
      if (p.network === 'h2') {
        I(2, 'h2-opts:');
        var th2 = alpnList(p.h2_host || p.host || '');
        if (th2.length) {
          I(3, 'host:');
          for (var ti = 0; ti < th2.length; ti++) I(4, '- ' + gScalar(th2[ti]));
        }
        I(3, 'path: ' + yq(p.h2_path || p.path || '/'));
      }
      if (p.network === 'http') httpOptsDump();

    } else if (t === 'vmess') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: vmess');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      I(2, 'udp: true');
      I(2, 'uuid: ' + gScalar(get(p, 'uuid', '')));
      I(2, 'alterId: ' + pyStr(get(p, 'aid', 0)));
      // 小写归一：vmess 的 security 内核按小写匹配
      I(2, 'cipher: ' + gScalar(String(get(p, 'method', get(p, 'cipher', 'auto'))).toLowerCase()));
      var tlsV = get(p, 'tls', 'none');
      if (truthy(tlsV) && tlsV !== 'none') {
        I(2, 'tls: true');
        if (truthy(p.sni) || truthy(p.servername)) {
          I(2, 'servername: ' + yq(p.sni || p.servername));
        }
        if (truthy(p.alpn)) {
          I(2, 'alpn:');
          var vl = alpnList(p.alpn);
          for (var i2 = 0; i2 < vl.length; i2++) I(3, '- ' + gScalar(vl[i2]));
        }
        // 官网 vmess 示例：alpn → fingerprint → client-fingerprint → skip-cert-verify。
        // fingerprint 是「证书固定」，和 client-fingerprint（uTLS 指纹）不是一回事。
        if (certFingerprint(p.fingerprint)) I(2, 'fingerprint: ' + gScalar(certFingerprint(p.fingerprint)));
        if (truthy(p.fp)) I(2, 'client-fingerprint: ' + gScalar(p.fp));
        // vless / vmess 也要读 skip-cert-verify：解析器产出的是 allow_insecure，不读的话
        // 自签证书节点的这个设置会被静默丢掉。
        if (truthy(p.allow_insecure)) I(2, 'skip-cert-verify: true');
        if (truthy(p.pbk)) {
          I(2, 'reality-opts:');
          I(3, 'public-key: ' + gScalar(p.pbk));
          if (truthy(p.sid)) I(3, 'short-id: ' + gScalar(p.sid));
        }
        tlsExtra(2);
      } else {
        I(2, 'tls: false');
      }
      I(2, 'network: ' + gScalar(get(p, 'net', 'tcp')));
      if (p.net === 'ws') {
        I(2, 'ws-opts:');
        I(3, 'path: ' + yq(p.path || '/'));
        if (truthy(p.host)) { I(3, 'headers:'); I(4, 'Host: ' + gScalar(p.host)); }
        wsExtra(3);
      }
      if (p.net === 'grpc' && truthy(p.grpc_service)) {
        I(2, 'grpc-opts:');
        I(3, 'grpc-service-name: ' + yq(p.grpc_service));
        grpcExtra(3);
      }
      if (p.net === 'h2') {
        // 分享链接里 h2 用的就是 host / path 两个参数：只认 h2_host / h2_path 会让
        // h2 节点的 host 整段丢失、path 回落成 "/"
        var h2h = p.h2_host || p.host;
        var h2pa = p.h2_path || p.path;
        if (truthy(h2h) || truthy(h2pa)) {
          I(2, 'h2-opts:');
          if (truthy(h2h)) {
            I(3, 'host:');
            var h2p = String(h2h).split(',');
            for (var i3 = 0; i3 < h2p.length; i3++) I(4, '- ' + gScalar(h2p[i3].trim()));
          }
          I(3, 'path: ' + yq(h2pa || '/'));
        }
      }
      if (p.net === 'http') httpOptsDump();
      if (truthy(pickD(p, 'packet-encoding'))) {
        I(2, 'packet-encoding: ' + gScalar(pickD(p, 'packet-encoding')));
      }

    } else if (t === 'vless') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: vless');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      I(2, 'udp: true');
      I(2, 'uuid: ' + gScalar(get(p, 'uuid', '')));
      var tlsOn = truthy(p.pbk) || truthy(truthy(p.security) && p.security !== 'none');
      if (tlsOn && truthy(p.flow)) I(2, 'flow: ' + gScalar(p.flow));
      if (tlsOn) {
        I(2, 'tls: true');
        if (truthy(p.sni)) I(2, 'servername: ' + yq(p.sni));
        if (truthy(p.alpn)) {
          I(2, 'alpn:');
          var ll = alpnList(p.alpn);
          for (var i5 = 0; i5 < ll.length; i5++) I(3, '- ' + gScalar(ll[i5]));
        }
        // 官网 vless 示例和 vmess 一样：alpn → fingerprint → client-fingerprint → skip-cert-verify
        if (certFingerprint(p.fingerprint)) I(2, 'fingerprint: ' + gScalar(certFingerprint(p.fingerprint)));
        if (truthy(p.fp)) I(2, 'client-fingerprint: ' + gScalar(p.fp));
        if (truthy(p.allow_insecure)) I(2, 'skip-cert-verify: true');
        if (truthy(p.pbk)) {
          I(2, 'reality-opts:');
          I(3, 'public-key: ' + gScalar(p.pbk));
          if (truthy(p.sid)) I(3, 'short-id: ' + gScalar(p.sid));
          if (truthy(p.spx)) I(3, 'support-x25519mlkem768: ' + (String(p.spx).toLowerCase() === 'true' ? 'true' : 'false'));
        }
        tlsExtra(2);
      }
      // 内核只认小写 none，NONE 会报 invaild vless encryption value
      if (truthy(p.encryption)) I(2, 'encryption: ' + yq(String(p.encryption).toLowerCase()));
      I(2, 'network: ' + gScalar(get(p, 'net', 'tcp')));
      if (p.net === 'ws') {
        I(2, 'ws-opts:');
        I(3, 'path: ' + yq(p.path || '/'));
        if (truthy(p.host)) { I(3, 'headers:'); I(4, 'Host: ' + gScalar(p.host)); }
        wsExtra(3);
      }
      if (p.net === 'grpc' && truthy(p.grpc_service)) {
        I(2, 'grpc-opts:');
        I(3, 'grpc-service-name: ' + yq(p.grpc_service));
        grpcExtra(3);
      }
      if (p.net === 'h2') {
        var v2h = p.h2_host || p.host;
        var v2pa = p.h2_path || p.path;
        if (truthy(v2h) || truthy(v2pa)) {
          I(2, 'h2-opts:');
          if (truthy(v2h)) {
            I(3, 'host:');
            var vh2 = String(v2h).split(',');
            for (var i5b = 0; i5b < vh2.length; i5b++) I(4, '- ' + gScalar(vh2[i5b].trim()));
          }
          I(3, 'path: ' + yq(v2pa || '/'));
        }
      }
      if (p.net === 'http') httpOptsDump();
      if (truthy(pickD(p, 'packet-encoding'))) {
        I(2, 'packet-encoding: ' + gScalar(pickD(p, 'packet-encoding')));
      }
      if (p.net === 'xhttp') {
        I(2, 'xhttp-opts:');
        if (truthy(p.xhttp_path)) I(3, 'path: ' + yq(get(p, 'xhttp_path', '/')));
        if (truthy(p.xhttp_host)) I(3, 'host: ' + gScalar(p.xhttp_host));
        // 官网：max-receive-buffer-per-stream 是字节数，内核校验 0..2147483647，
        // 超上限会整份配置拒载（vless.go: "must be between 0 and 2147483647 bytes"）。
        // 0 保持库默认、非法值同样不写，别为一个可选字段让整份配置死掉。
        var xrw = parseInt(get(p, 'xhttp_max_receive_buffer_per_stream', 0), 10) || 0;
        if (xrw > 0 && xrw <= 2147483647) I(3, 'max-receive-buffer-per-stream: ' + xrw);
        if (truthy(p.xhttp_mode)) I(3, 'mode: ' + gScalar(p.xhttp_mode));
        if (isDict(p.xhttp_extra)) dictDump(p.xhttp_extra, 3);
      }

    } else if (t === 'hysteria2') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: hysteria2');
      I(2, 'server: ' + gScalar(p.server));
      // ⚠️ 原生 YAML 可以只写 `ports:` 不写 `port:`（内核认），别输出 `port: None`。
      if (truthy(p.port)) I(2, 'port: ' + pyStr(p.port));
      if (truthy(p.ports)) I(2, 'ports: ' + gScalar(p.ports));
      if (truthy(p.hop_interval)) I(2, 'hop-interval: ' + gScalar(p.hop_interval));
      I(2, 'password: ' + yq(get(p, 'password', '')));
      if (truthy(p.up)) I(2, 'up: ' + gScalar(p.up));
      if (truthy(p.down)) I(2, 'down: ' + gScalar(p.down));
      // 官方 hysteria2 模板：bbr-profile 排在 obfs 之前
      if (truthy(p.bbr_profile)) I(2, 'bbr-profile: ' + yq(p.bbr_profile));
      // hysteria2 的 obfs 只认 salamander，且内核大小写敏感（Salamander 会被拒）
      if (truthy(p.obfs)) I(2, 'obfs: ' + gScalar(String(p.obfs).toLowerCase()));
      if (truthy(p.obfs_password)) I(2, 'obfs-password: ' + yq(p.obfs_password));
      if (truthy(pickD(p, 'obfs-min-packet-size'))) {
        I(2, 'obfs-min-packet-size: ' + gScalar(pickD(p, 'obfs-min-packet-size')));
      }
      if (truthy(pickD(p, 'obfs-max-packet-size'))) {
        I(2, 'obfs-max-packet-size: ' + gScalar(pickD(p, 'obfs-max-packet-size')));
      }
      if (truthy(p.sni)) I(2, 'sni: ' + yq(p.sni));
      // 官方模板里 skip-cert-verify 是可选行，只在为真时出现（写 false 是噪音）
      if (truthy(p.insecure)) I(2, 'skip-cert-verify: true');
      // 官网 hysteria2 示例里紧跟 skip-cert-verify 的是 name-cert-verify
      if (truthy(p.name_cert_verify)) I(2, 'name-cert-verify: ' + gScalar(p.name_cert_verify));
      // 官方示例顺序：sni → skip-cert-verify → name-cert-verify → fingerprint → alpn。
      // fingerprint 就是证书固定（pinSHA256 落到这里）。
      if (certFingerprint(p.fingerprint)) I(2, 'fingerprint: ' + yq(certFingerprint(p.fingerprint)));
      if (truthy(p.alpn)) {
        I(2, 'alpn:');
        var hl = alpnList(p.alpn);
        for (var i6 = 0; i6 < hl.length; i6++) I(3, '- ' + gScalar(hl[i6]));
      }
      var hRealm = pickD(p, 'realm-opts');
      if (isDict(hRealm)) { I(2, 'realm-opts:'); dictDump(hRealm, 3); }
      if (truthy(pickD(p, 'handshake-timeout'))) {
        I(2, 'handshake-timeout: ' + gScalar(pickD(p, 'handshake-timeout')));
      }
      // 注意：hysteria2 没有 fast-open（Hysteria2Option 里没有这个字段）。

    } else if (t === 'hysteria') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: hysteria');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      I(2, 'auth-str: ' + yq(get(p, 'auth_str', '')));
      // 官方 hysteria 模板：obfs / alpn 紧跟 auth-str，排在 protocol 之前
      if (truthy(p.obfs)) I(2, 'obfs: ' + gScalar(p.obfs));
      if (truthy(p.alpn)) {
        // mihomo 的 hysteria ALPN 是 []string —— 写成标量会直接报
        // "'alpn' is not a slice" 拒绝加载整份配置。
        I(2, 'alpn:');
        var yl = alpnList(p.alpn);
        for (var i7 = 0; i7 < yl.length; i7++) I(3, '- ' + gScalar(yl[i7]));
      }
      I(2, 'protocol: ' + gScalar(get(p, 'protocol', 'udp')));
      if (truthy(p.up)) I(2, 'up: ' + gScalar(p.up));
      if (truthy(p.down)) I(2, 'down: ' + gScalar(p.down));
      if (truthy(p.sni)) I(2, 'sni: ' + gScalar(p.sni));
      if (truthy(p.insecure)) I(2, 'skip-cert-verify: true');
      // 官网 hysteria 示例：sni → skip-cert-verify → name-cert-verify → … → fingerprint
      if (truthy(p.name_cert_verify)) I(2, 'name-cert-verify: ' + gScalar(p.name_cert_verify));
      if (certFingerprint(p.fingerprint)) I(2, 'fingerprint: ' + yq(certFingerprint(p.fingerprint)));
      // hysteria 有 fast-open（官方示例里排在最后），hysteria2 没有
      if (truthy(p.fast_open)) I(2, 'fast-open: true');

    } else if (t === 'tuic') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: tuic');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      var tIp = pickD(p, 'ip');
      if (truthy(tIp) && String(tIp) !== String(p.server)) I(2, 'ip: ' + gScalar(tIp));
      // ⚠️ Number()：YAML 里写成 "4"（字符串）也算 v4，不然 token 会丢
      if (truthy(p.token) && Number(p.version) === 4) {
        I(2, 'token: ' + yq(p.token));
      } else {
        I(2, 'uuid: ' + gScalar(get(p, 'uuid', '')));
        I(2, 'password: ' + yq(get(p, 'password', '')));
      }
      // 官方 tuic 模板顺序：heartbeat-interval / alpn 紧接凭据，
      // 然后 disable-sni → congestion-controller → bbr-profile → 最后 sni
      if (truthy(p.heartbeat)) I(2, 'heartbeat-interval: ' + gScalar(p.heartbeat));
      if (truthy(p.alpn)) {
        var ta = Array.isArray(p.alpn) ? p.alpn : String(p.alpn).split(',');
        var taOut = [];
        for (var i8 = 0; i8 < ta.length; i8++) {
          if (String(ta[i8]).trim()) taOut.push(gScalar(String(ta[i8]).trim()));
        }
        I(2, 'alpn: [' + taOut.join(', ') + ']');
      }
      if (truthy(p.disable_sni)) I(2, 'disable-sni: true');
      if (truthy(p.reduce_rtt)) I(2, 'reduce-rtt: true');
      if (truthy(p.request_timeout)) I(2, 'request-timeout: ' + gScalar(p.request_timeout));
      if (truthy(p.udp_relay_mode)) I(2, 'udp-relay-mode: ' + gScalar(p.udp_relay_mode));
      if (truthy(p.congestion)) I(2, 'congestion-controller: ' + gScalar(p.congestion));
      if (truthy(p.bbr_profile)) I(2, 'bbr-profile: ' + yq(p.bbr_profile));
      if (truthy(p.max_udp)) I(2, 'max-udp-relay-packet-size: ' + gScalar(p.max_udp));
      if (truthy(p.fast_open)) I(2, 'fast-open: true');
      if (truthy(p.insecure)) I(2, 'skip-cert-verify: true');
      if (truthy(pickD(p, 'max-open-streams'))) {
        I(2, 'max-open-streams: ' + gScalar(pickD(p, 'max-open-streams')));
      }
      if (truthy(pickD(p, 'name-cert-verify'))) {
        I(2, 'name-cert-verify: ' + gScalar(pickD(p, 'name-cert-verify')));
      }
      if (truthy(p.sni)) I(2, 'sni: ' + yq(p.sni));

    } else if (t === 'wireguard') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: wireguard');
      var wgPeers = Array.isArray(p.peers) ? p.peers : null;
      var wgFull = !!(wgPeers && wgPeers.length);
      I(2, 'private-key: ' + yq(get(p, 'private_key', '')));
      if (!wgFull) {
        I(2, 'server: ' + gScalar(p.server));
        I(2, 'port: ' + pyStr(p.port));
      }
      if (truthy(p.ip)) I(2, 'ip: ' + gScalar(p.ip));
      if (truthy(p.ipv6)) I(2, 'ipv6: ' + gScalar(p.ipv6));
      if (!wgFull) I(2, 'public-key: ' + yq(get(p, 'public_key', '')));
      if (wgFull) {
        I(2, 'peers:');
        for (var wp = 0; wp < wgPeers.length; wp++) {
          var pr = wgPeers[wp] || {};
          I(3, '- server: ' + gScalar(pr.server));
          I(4, 'port: ' + pyStr(pr.port));
          var prPub = pr['public-key'] || pr.public_key;
          if (truthy(prPub)) I(4, 'public-key: ' + yq(prPub));
          var prAi = pr['allowed-ips'] || pr.allowed_ips;
          if (truthy(prAi)) I(4, 'allowed-ips: [' + alpnList(prAi).map(gScalar).join(', ') + ']');
          var prPsk = pr['pre-shared-key'] || pr.psk;
          if (truthy(prPsk)) I(4, 'pre-shared-key: ' + yq(prPsk));
          if (truthy(pr.reserved)) {
            var wgr = wgReserved(pr.reserved);
            if (wgr) I(4, 'reserved: ' + wgr);
          }
        }
      }
      // allowed-ips 官网排在 public-key 之后、pre-shared-key 之前
      if (!wgFull && truthy(p.allowed_ips)) {
        I(2, 'allowed-ips: [' + alpnList(p.allowed_ips).map(gScalar).join(', ') + ']');
      }
      if (!wgFull && truthy(p.psk)) I(2, 'pre-shared-key: ' + yq(p.psk));
      if (!wgFull && truthy(p.reserved)) {
        var wgRev = wgReserved(p.reserved);
        if (wgRev) I(2, 'reserved: ' + wgRev);
      }
      // ⚠️ 官网 wg 示例的顺序是 persistent-keepalive → ip-stack → udp → mtu，
      // 别写成 mtu → udp → persistent-keepalive（见 README 差异表）。
      if (truthy(p.keepalive)) I(2, 'persistent-keepalive: ' + gScalar(p.keepalive));
      if (truthy(p.ip_stack) && typeof p.ip_stack === 'object' && !Array.isArray(p.ip_stack)) {
        I(2, 'ip-stack:');
        if (truthy(p.ip_stack.mode)) I(3, 'mode: ' + gScalar(p.ip_stack.mode));
        if (truthy(p.ip_stack['congestion-controller'])) {
          I(3, 'congestion-controller: ' + gScalar(p.ip_stack['congestion-controller']));
        }
      }
      I(2, 'udp: true');
      if (truthy(p.mtu)) I(2, 'mtu: ' + gScalar(p.mtu));
      if (truthy(p.dialer_proxy)) I(2, 'dialer-proxy: ' + gScalar(p.dialer_proxy));
      if (truthy(p.remote_dns_resolve)) I(2, 'remote-dns-resolve: true');
      // dns 是列表（官方形态 dns: [ 1.1.1.1, 8.8.8.8 ]），只在 remote-dns-resolve 为真时生效
      if (truthy(p.dns)) {
        I(2, 'dns: [' + alpnList(p.dns).map(gScalar).join(', ') + ']');
      }
      if (truthy(p.amnezia)) {
        I(2, 'amnezia-wg-option:');
        for (var ak in p.amnezia) {
          if (!Object.prototype.hasOwnProperty.call(p.amnezia, ak)) continue;
          if (truthy(p.amnezia[ak])) I(3, gKey(ak) + ': ' + gScalar(p.amnezia[ak]));
        }
      }

    } else if (t === 'snell') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: snell');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      I(2, 'psk: ' + yq(get(p, 'psk', '')));
      var snVer = Number(get(p, 'version', 0));
      // 官网字段：userkey 是顶层，仅 v6；非 v6 不输出。
      // 内核限制 255 字节（snell.go: "userkey must be at most 255 bytes"），超长同样不写。
      if (snVer === 6 && truthy(p.userkey) && utf8Bytes(p.userkey) <= 255) {
        I(2, 'userkey: ' + gScalar(p.userkey));
      }
      if (truthy(p.version)) I(2, 'version: ' + gScalar(p.version));
      // Snell v6（mihomo 1.19.34 起）多了个**顶层** `mode`（default / unshaped / unsafe-raw）；
      // 而且 v6 不再走 simple-obfs 那一层：带 tls / http 的 obfs 会被内核直接拒载
      // （adapter/outbound/snell.go: "version 6 does not support obfs mode"）。
      // 所以 v6 只写 mode、不写 obfs-opts；旧版本照旧。
      // 官网顺序：psk → userkey → version → udp → reuse → mode → obfs-opts。
      if (truthy(p.udp)) I(2, 'udp: true');
      if (truthy(p.reuse)) I(2, 'reuse: true');
      if (snVer === 6 && truthy(p.mode)) I(2, 'mode: ' + gScalar(p.mode));
      var snFp = p.fp || p['client-fingerprint'];
      if (truthy(snFp)) I(2, 'client-fingerprint: ' + gScalar(snFp));
      if (snVer !== 6) {
        // obfs-opts 的子键随 mode 不同而不同：http 只要 mode+host，shadow-tls 还要
        // password/version/alpn，restls 要 version-hint，jls 要 username/password。
        var snO = (p.obfs_opts !== null && typeof p.obfs_opts === 'object' &&
          !Array.isArray(p.obfs_opts)) ? p.obfs_opts : null;
        var snMode = snO ? get(snO, 'mode', p.obfs) : p.obfs;
        if (truthy(snMode)) {
          I(2, 'obfs-opts:');
          I(3, 'mode: ' + gScalar(snMode));
          var snHost = snO ? get(snO, 'host', p.obfs_host) : p.obfs_host;
          if (truthy(snHost)) I(3, 'host: ' + gScalar(snHost));
          if (snO) {
            var SN_KEYS = ['username', 'password', 'version', 'version-hint', 'restls-script', 'alpn'];
            for (var sk = 0; sk < SN_KEYS.length; sk++) {
              if (!truthy(snO[SN_KEYS[sk]])) continue;
              if (SN_KEYS[sk] === 'alpn') {
                var sa = alpnList(snO.alpn);
                I(3, 'alpn: [' + sa.map(gScalar).join(', ') + ']');
              } else {
                I(3, SN_KEYS[sk] + ': ' + gScalar(snO[SN_KEYS[sk]]));
              }
            }
          } else {
            if (truthy(p.obfs_username)) I(3, 'username: ' + gScalar(p.obfs_username));
            if (truthy(p.obfs_password)) I(3, 'password: ' + yq(p.obfs_password));
            if (truthy(p.obfs_version)) I(3, 'version: ' + gScalar(p.obfs_version));
            if (truthy(p.obfs_version_hint)) I(3, 'version-hint: ' + gScalar(p.obfs_version_hint));
          }
        }
      }

    } else if (t === 'http') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: http');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      if (truthy(p.username)) I(2, 'username: ' + yq(p.username));
      if (truthy(p.password)) I(2, 'password: ' + yq(p.password));
      if (truthy(p.tls)) {
        I(2, 'tls: true');
        if (getFlag(p, 'skip_cert_verify', 'allow_insecure', 'insecure', 'skip-cert-verify')) {
          I(2, 'skip-cert-verify: true');
        }
        if (truthy(p.sni)) I(2, 'sni: ' + yq(p.sni));
        if (certFingerprint(p.fingerprint)) I(2, 'fingerprint: ' + gScalar(certFingerprint(p.fingerprint)));
      }

    } else if (t === 'socks5') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: socks5');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      if (truthy(p.username)) I(2, 'username: ' + yq(p.username));
      if (truthy(p.password)) I(2, 'password: ' + yq(p.password));
      if (truthy(p.tls)) I(2, 'tls: true');
      // 官方 socks.md 示例顺序：tls → fingerprint → skip-cert-verify → udp。
      if (certFingerprint(p.fingerprint)) I(2, 'fingerprint: ' + gScalar(certFingerprint(p.fingerprint)));
      if (getFlag(p, 'skip_cert_verify', 'allow_insecure', 'insecure', 'skip-cert-verify')) {
        I(2, 'skip-cert-verify: true');
      }
      I(2, 'udp: true');

    } else if (t === 'ssh') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: ssh');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      I(2, 'username: ' + yq(get(p, 'username', '')));
      // 只用私钥的节点不写空 password（mihomo 会当成空口令去认证，噪音且容易误判）
      if (truthy(get(p, 'password', ''))) I(2, 'password: ' + yq(p.password));
      // 键名两种写法都吃：链接解析器给 private_key，Clash YAML 给 private-key。
      var sshPk = p.private_key || p['private-key'];
      if (truthy(sshPk)) I(2, 'private-key: ' + yq(sshPk));
      var sshPkp = p.private_key_passphrase || p['private-key-passphrase'];
      if (truthy(sshPkp)) I(2, 'private-key-passphrase: ' + yq(sshPkp));

    } else if (t === 'shadowtls') {
      I(1, '- name: ' + yq(p.name));
      I(2, 'type: ss');
      I(2, 'server: ' + gScalar(p.server));
      I(2, 'port: ' + pyStr(p.port));
      I(2, 'cipher: chacha20-ietf-poly1305');
      I(2, 'password: ' + yq(get(p, 'password', '')));
      I(2, 'plugin: shadow-tls');
      I(2, 'plugin-opts:');
      I(3, 'host: ' + yq(get(p, 'host', 'cloud.tencent.com')));
      I(3, 'password: ' + yq(get(p, 'password', '')));
      I(3, 'version: ' + gScalar(get(p, 'version', 2)));
      // shadow-tls 的 uTLS 指纹走的是 ss 层的 client-fingerprint，不是 plugin-opts
      // 里的 fingerprint —— 真实字段是 ShadowTLSOption.ClientFingerprint。
      var stFp = p.fp || p['client-fp'] || p['client-fingerprint'];
      if (truthy(stFp)) I(2, 'client-fingerprint: ' + gScalar(stFp));

    } else {
      // 没手写分支的类型：通用透传（用原始字典，保持 mihomo 原生键名）
      L = renderGeneric(raw);
    }

    commonExtra();

    if (dual && IPVERSION_TYPES.indexOf(t) !== -1 && !hasIpVersion(L)) {
      // 节点自带 ip-version 就沿用（订阅里可能是 ipv4 / ipv6-prefer），没有才补默认的 dual；
      // render_generic 已经把自带那条写过了，所以要判重。官网 ss 示例把 ip-version 排在 plugin 之前。
      var idx = L.length;
      if (t === 'ss' || t === 'shadowtls') {
        for (var i10 = 0; i10 < L.length; i10++) {
          if (L[i10].replace(/^\s+/, '').indexOf('plugin:') === 0) { idx = i10; break; }
        }
      }
      L.splice(idx, 0, '    ip-version: ' + gScalar(get(p, 'ip-version', undefined) || 'dual'));
    }
    // SS 的 UDP-over-TCP 放在节点最后一行（ip-version / plugin / 通用字段之后）。
    // forceUot：界面「SS UDP over TCP」开关打开时强制写；关掉时仍保留
    // YAML / 订阅里自带的 udp-over-tcp，不能因为开关没勾就把已有设置吞掉。
    // 有版本号时 version 紧挨在 true 前面，保证 udp-over-tcp: true 始终是最后一行。
    if (t === 'ss') {
      if (truthy(p.udp_over_tcp_version)) {
        I(2, 'udp-over-tcp-version: ' + gScalar(p.udp_over_tcp_version));
      }
      if (truthy(p.udp_over_tcp) || forceUot) {
        I(2, 'udp-over-tcp: true');
      }
    }
    return L;
  }

  MH.proxyToYaml = proxyToYaml;
  MH.SS_CIPHERS = SS_CIPHERS;
  MH.VMESS_CIPHERS = VMESS_CIPHERS;
  MH.SSR_CIPHERS = SSR_CIPHERS;
  MH.SSR_OBFS = SSR_OBFS;
  MH.SSR_PROTOCOLS = SSR_PROTOCOLS;
  MH.ssPluginInfo = ssPluginInfo;
  MH.ssOpt = ssOpt;
  MH.utf8Bytes = utf8Bytes;
})(typeof globalThis !== 'undefined' ? globalThis : this);
