import assert from 'node:assert/strict';
import worker from './index.js';

const calls = [];
globalThis.fetch = async (url, opts = {}) => {
  calls.push({ url: String(url), method: opts.method, redirect: opts.redirect, cacheTtl: opts.cf && opts.cf.cacheTtl });
  // 只有资产域（github.com）的 /releases/latest 是 302 跳转；api.github.com 的同名接口直接给 JSON
  let decodedUrl = String(url);
  try { decodedUrl = decodeURIComponent(decodedUrl); } catch { /* keep raw */ }
  if (String(url).includes('github.com/') && !String(url).includes('api.github.com') && /\/releases\/latest\/?$/.test(decodedUrl)) {
    return new Response(null, { status: 302, headers: { location: 'https://github.com/MetaCubeX/mihomo/releases/tag/v1.2.3' } });
  }
  return new Response('{"assets":[]}', { status: 200, headers: { 'content-type': 'application/json' } });
};
const env = { ASSETS: { fetch: async () => new Response('asset', { status: 200 }) } };

const cases = [
  ['/gh-api/repos/MetaCubeX/mihomo/releases/tags/v1.2.3', 200],
  ['/gh-api/repos/MetaCubeX/metacubexd/releases?per_page=10', 200],
  ['/gh-api/repos/OpenWrt-MTUN-XD/OpenWrt-MTUN-XD/releases/latest', 200],
  ['/gh-api/repos/OpenWrt-MTUN-XD/Other/releases/latest', 403],
  ['/gh-api/repos/evil/repo/releases/tag/v1', 403],
  ['/gh-api/repos/MetaCubeX/mihomo/contents/x', 403],
  ['/gh/MetaCubeX/mihomo/releases/download/v1.2.3/mihomo.gz', 200],
  ['/gh/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb', 200],
  ['/gh/MetaCubeX/meta-rules-dat/releases/download/%6c%61test/geoip.metadb', 200],
  ['/gh/MetaCubeX/metacubexd/releases/latest', 302],
  ['/gh/MetaCubeX/metacubexd/releases/latest/', 302],
  ['/gh/MetaCubeX/metacubexd/releases/%6c%61test', 302],
  ['/gh/MetaCubeX/mihomo/archive/main.zip', 403],
  ['/gh/evil/repo/releases/download/v1/x', 403],
  ['/gh/MetaCubeX/mihomo/%2e%2e/evil/repo/releases/download/v1/x', 403],
  ['/static.txt', 200],
];

for (const [path, want] of cases) {
  const res = await worker.fetch(new Request('https://cf.example' + path), env);
  assert.equal(res.status, want, path);
}

const post = await worker.fetch(new Request('https://cf.example/static.txt', { method: 'POST' }), env);
assert.equal(post.status, 405);
assert.ok(calls.some((c) => c.redirect === 'manual'));

// latest 资产是移动指针，必须短缓存；固定版本资产才允许 24h。
const latestAsset = calls.find((c) => c.url.includes('/releases/download/latest/geoip.metadb'));
assert.equal(latestAsset && latestAsset.cacheTtl, 60, 'latest release asset uses short TTL');
assert.ok(latestAsset && latestAsset.url.endsWith('/geoip.metadb?__mtun_ttl=60'), 'latest asset uses TTL-scoped cache key');
const versioned = calls.find((c) => c.url.endsWith('/releases/download/v1.2.3/mihomo.gz'));
assert.equal(versioned && versioned.cacheTtl, 86400, 'versioned release asset keeps long TTL');
assert.ok(versioned && !versioned.url.includes('__mtun_ttl'), 'versioned asset keeps the original cache key');
const latestMeta = calls.find((c) => c.url.startsWith('https://github.com/') && c.url.endsWith('/releases/latest'));
assert.equal(latestMeta && latestMeta.cacheTtl, 60, 'latest release metadata uses short TTL');
const slashLatestMeta = calls.find((c) => c.url.endsWith('/releases/latest/'));
assert.equal(slashLatestMeta && slashLatestMeta.cacheTtl, 60, 'trailing-slash latest metadata uses short TTL');
const encLatestAsset = calls.find((c) => c.url.includes('/releases/download/%6c%61test/geoip.metadb'));
assert.equal(encLatestAsset && encLatestAsset.cacheTtl, 60, 'percent-encoded latest release asset uses short TTL');
assert.ok(encLatestAsset && encLatestAsset.url.endsWith('/geoip.metadb?__mtun_ttl=60'), 'percent-encoded latest asset uses TTL-scoped cache key');
const encLatestMeta = calls.find((c) => c.url.startsWith('https://github.com/') && c.url.endsWith('/releases/%6c%61test'));
assert.equal(encLatestMeta && encLatestMeta.cacheTtl, 60, 'percent-encoded latest metadata uses short TTL');
const apiCall = calls.find((c) => c.url.includes('/repos/MetaCubeX/mihomo/releases/tags/v1.2.3'));
assert.equal(apiCall && apiCall.cacheTtl, 300, 'API metadata cache stays 300s');
const latestAssetRes = await worker.fetch(new Request('https://cf.example/gh/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb'), env);
assert.equal(latestAssetRes.headers.get('cache-control'), 'public, max-age=60', 'latest asset advertises 60s cache');
const latestMetaRes = await worker.fetch(new Request('https://cf.example/gh/MetaCubeX/metacubexd/releases/latest'), env);
assert.equal(latestMetaRes.headers.get('cache-control'), 'public, max-age=60', 'latest metadata advertises 60s cache');
const slashLatestMetaRes = await worker.fetch(new Request('https://cf.example/gh/MetaCubeX/metacubexd/releases/latest/'), env);
assert.equal(slashLatestMetaRes.headers.get('cache-control'), 'public, max-age=60', 'trailing-slash latest metadata advertises 60s cache');
console.log('worker allowlist ok');
