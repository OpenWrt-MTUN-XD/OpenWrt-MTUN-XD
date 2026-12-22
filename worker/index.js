// Cloudflare Worker: proxy GitHub release metadata and assets through the CF edge.
//
// Only the release metadata/assets we actually consume are allowed: upstream kernels and
// dashboards, plus this repo itself (the maintenance center compares the suite version).
// Static assets in dist/ remain the fallback for every other path.
const ALLOW = new Set([
  'MetaCubeX/mihomo',
  'MetaCubeX/metacubexd',
  'MetaCubeX/meta-rules-dat',
  'OpenWrt-MTUN-XD/OpenWrt-MTUN-XD',
]);

function decodePath(path) {
  try {
    return decodeURIComponent(path);
  } catch {
    return '';
  }
}

function allowed(kind, decoded) {
  if (!decoded) return false;
  const seg = decoded.split('/').filter(Boolean);
  if (seg.some((s) => s === '.' || s === '..')) return false;

  if (kind === 'api') {
    // /gh-api/repos/<owner>/<repo>/releases...
    return seg[0] === 'repos' &&
      seg.length >= 4 &&
      seg[3] === 'releases' &&
      ALLOW.has(seg[1] + '/' + seg[2]);
  }

  // /gh/<owner>/<repo>/releases/latest or .../releases/download/...
  return seg.length >= 4 &&
    seg[2] === 'releases' &&
    (seg[3] === 'latest' || seg[3] === 'download') &&
    ALLOW.has(seg[0] + '/' + seg[1]);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method !== 'GET' && request.method !== 'HEAD') {
      return new Response('method not allowed', { status: 405 });
    }

    let kind = '';
    let rest = '';
    if (url.pathname.startsWith('/gh-api/')) {
      kind = 'api';
      rest = url.pathname.slice('/gh-api'.length) + url.search;
    } else if (url.pathname.startsWith('/gh/')) {
      kind = 'asset';
      rest = url.pathname.slice('/gh'.length) + url.search;
    } else {
      return env.ASSETS.fetch(request);
    }

    const path = rest.split('?')[0];
    const decoded = decodePath(path);
    if (!allowed(kind, decoded)) return new Response('forbidden', { status: 403 });

    const latest = kind === 'asset' && /\/releases\/latest(?:\/|$)/.test(decoded);
    const latestAsset = kind === 'asset' && /\/releases\/download\/latest(?:\/|$)/.test(decoded);
    const origin = kind === 'api' ? 'https://api.github.com' : 'https://github.com';
    // `latest` 是移动指针：元数据和 latest 下载资产都只缓存 60s，避免新 Release 发布后
    // 安装器仍拿到旧的核心/面板/GEO；带版本号的资产不可变，继续缓存 24h。
    const ttl = kind === 'api' ? 300 : (latest || latestAsset) ? 60 : 86400;

    try {
      // latest 资产用带 TTL 的查询参数作为缓存键：既绕开旧 worker 留下的 24h 子请求缓存，
      // 也避免以后调整 TTL 时继续被旧键挡住。只影响上游 fetch，客户端 URL 不变。
      let upstreamUrl = origin + rest;
      if (latestAsset) upstreamUrl += (rest.indexOf('?') === -1 ? '?' : '&') + '__mtun_ttl=' + ttl;
      const upstream = await fetch(upstreamUrl, {
        method: request.method,
        redirect: latest ? 'manual' : 'follow',
        headers: {
          'user-agent': 'MTUN-XD',
          ...(kind === 'api' ? { accept: 'application/vnd.github+json' } : {}),
        },
        cf: { cacheEverything: true, cacheTtl: ttl },
      });
      const headers = new Headers(upstream.headers);
      headers.set('access-control-allow-origin', '*');
      if (latest || latestAsset) headers.set('cache-control', 'public, max-age=60');
      return new Response(upstream.body, {
        status: upstream.status,
        statusText: upstream.statusText,
        headers,
      });
    } catch {
      return new Response('bad gateway', { status: 502 });
    }
  },
};
