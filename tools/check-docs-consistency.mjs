/**
 * 文档与源码一致性检查。
 *
 * 拦以下「文档写错、用户照着做会踩空」的问题（原有五类 + README/docs 同步门禁 + 构建语法）：
 *   1. 代理组名缺双引号 —— 生成器用 yq() 序列化组名，输出恒为双引号标量
 *      （`- name: "独享🌐出口"`）；文档写成裸值，与真实配置对不上。
 *   2. 文档里的 GEOSITE / GEOIP 分类在源码中不存在 —— 等于描述了没实现的行为。
 *   3. 节点导入页列出的分享链接前缀与 parsers.js 的解析表不一致。
 *   4. 配置预览区按钮文案未全部写进 guide/config-tool.md —— 新增/改名按钮时文档会漏同步。
 *   5. README.md / README.en.md 功能特性条目数量不一致，或 MTU / IPv6 建议未写入
 *      README 功能列表与 docs-site 对应说明。
 *   6. docs-site Markdown 中未用 <span v-pre> 包裹或放进代码块的 `{{ ... }}`
 *      Vue 插值 —— VitePress 会把行内代码里的字面量模板当表达式求值，导致页面
 *      渲染报错（reference/release.md 的 `${{ github.run_id }}` 曾出现该问题）。
 *
 * 只读 docs-site/*.md 与 generator/app 下的源码，不依赖构建产物。
 */
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';

const ROOT = process.cwd();
const DOCS = join(ROOT, 'docs-site');
const APP = join(ROOT, 'generator', 'app');

const errors = [];
const fail = (msg) => errors.push(msg);

function walk(dir, out = []) {
  for (const name of readdirSync(dir)) {
    if (name === 'node_modules' || name === '.vitepress') continue;
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p, out);
    else out.push(p);
  }
  return out;
}

const mdFiles = walk(DOCS).filter((p) => p.endsWith('.md'));
const jsFiles = walk(APP).filter((p) => p.endsWith('.js'));

for (const f of mdFiles) {
  readFileSync(f, 'utf8').split('\n').forEach((line, i) => {
    const m = line.match(/^\s*-\s+name:\s*(.*)$/);
    if (!m) return;
    const v = m[1].trim();
    if (!v || v.startsWith('"') || v.startsWith("'")) return;
    if (/[^\x00-\x7F]/.test(v)) {
      fail(`${relative(ROOT, f)}:${i + 1} 组名未加双引号：${v}`);
    }
  });
}

const TARGET = /^(?:GEOSITE|GEOIP),([A-Za-z0-9_!.\-]+)/;
const srcText = jsFiles.map((f) => readFileSync(f, 'utf8')).join('\n');
const codeTargets = new Set();
for (const line of srcText.split('\n')) {
  for (const m of line.matchAll(/(?:GEOSITE|GEOIP),([A-Za-z0-9_!.\-]+)/g)) codeTargets.add(m[1]);
}

for (const f of mdFiles) {
  readFileSync(f, 'utf8').split('\n').forEach((line, i) => {
    const m = line.match(TARGET);
    if (m && !codeTargets.has(m[1])) {
      fail(`${relative(ROOT, f)}:${i + 1} 规则分类在源码中不存在：${m[1]}`);
    }
  });
}

const parsers = readFileSync(join(APP, 'core', 'parsers.js'), 'utf8');
const codeSchemes = new Set();
for (const m of parsers.matchAll(/\['([a-z0-9]+):\/\/',\s*parse[A-Za-z0-9]+\]/g)) codeSchemes.add(m[1]);

const importMd = readFileSync(join(DOCS, 'guide', 'import.md'), 'utf8');
const section = importMd.split('## 方式三：粘贴链接')[1]?.split(/\n## /)[0] ?? '';
const docSchemes = new Set();
for (const m of section.matchAll(/`([a-z0-9]+):\/\//g)) docSchemes.add(m[1]);

const missing = [...codeSchemes].filter((s) => !docSchemes.has(s));
const extra = [...docSchemes].filter((s) => !codeSchemes.has(s));
if (missing.length) fail(`guide/import.md 未列出：${missing.join(', ')}`);
if (extra.length) fail(`guide/import.md 列了源码不支持的：${extra.join(', ')}`);

// 4. 配置预览区按钮文案必须全部写进 guide/config-tool.md —— 新增或改名按钮时防止文档漏同步。
const indexHtml = readFileSync(join(ROOT, 'generator', 'index.html'), 'utf8');
const buttonLabels = [];
for (const m of indexHtml.matchAll(/id="(?:download|copy|apply|backup|restore)-btn"[^>]*>([^<]+)</g)) {
  buttonLabels.push(m[1].trim());
}
if (buttonLabels.length !== 5) fail(`generator/index.html 配置预览按钮数量异常：${buttonLabels.length}（预期 5）`);
const configToolMd = readFileSync(join(DOCS, 'guide', 'config-tool.md'), 'utf8');
const missingLabels = buttonLabels.filter((label) => !configToolMd.includes(label));
if (missingLabels.length) fail(`guide/config-tool.md 未写配置预览按钮：${missingLabels.join('、')}`);

// 5. README 功能特性同步 + MTU / IPv6 建议文档门禁。
function featureItems(text, heading) {
  const lines = text.split('\n');
  const start = lines.findIndex((line) => line.trim() === heading);
  if (start === -1) return null;
  const items = [];
  for (let i = start + 1; i < lines.length; i++) {
    if (/^#{1,6}\s/.test(lines[i])) break;
    if (lines[i].startsWith('- ')) items.push(lines[i]);
  }
  return items;
}

const readmeZh = readFileSync(join(ROOT, 'README.md'), 'utf8');
const readmeEn = readFileSync(join(ROOT, 'README.en.md'), 'utf8');
const featureZh = featureItems(readmeZh, '### 功能特性');
const featureEn = featureItems(readmeEn, '### Features');
if (!featureZh) fail('README.md 缺少 ### 功能特性 小节');
if (!featureEn) fail('README.en.md 缺少 ### Features 小节');
if (featureZh && featureEn && featureZh.length !== featureEn.length) {
  fail(`README 中英文功能特性条目数量不一致：${featureZh.length} / ${featureEn.length}`);
}
if (featureZh && !featureZh.some((line) => line.includes('MTU / IPv6 建议'))) {
  fail('README.md 功能特性缺少「MTU / IPv6 建议」条目');
}
if (featureEn && !featureEn.some((line) => line.includes('MTU / IPv6 advice'))) {
  fail('README.en.md Features 缺少「MTU / IPv6 advice」条目');
}
const tunMd = readFileSync(join(DOCS, 'config', 'tun.md'), 'utf8');
const adviceDocs = [
  ['config/tun.md', tunMd],
  ['guide/config-tool.md', configToolMd],
];
for (const [rel, text] of adviceDocs) {
  if (!/MTU\s*\/\s*IPv6[^\n]*建议/.test(text)) fail(`${rel} 缺少 MTU / IPv6 建议说明`);
}

// 6. 字面量模板（如 GitHub Actions 的 `${{ github.run_id }}`）必须放进 v-pre 或围栏代码块，
//    否则 VitePress 的 Vue 编译器会把它当插值表达式求值，SSR 报错。
for (const f of mdFiles) {
  let fence = null;
  readFileSync(f, 'utf8').split('\n').forEach((line, i) => {
    const fm = line.match(/^\s*(`{3,}|~{3,})/);
    if (fm) {
      if (!fence) fence = fm[1][0];
      else if (fm[1][0] === fence) fence = null;
      return;
    }
    if (fence) return;
    const stripped = line.replace(/<span v-pre>.*?<\/span>/g, '');
    if (stripped.includes('{{')) {
      fail(`${relative(ROOT, f)}:${i + 1} 未转义 Vue 插值 {{ ... }}：请用 <span v-pre> 包裹或移入围栏代码块`);
    }
  });
}

if (errors.length) {
  console.error('文档一致性检查未通过：');
  for (const e of errors) console.error('  ✘ ' + e);
  process.exit(1);
}
console.log(
  `文档一致性检查通过：${mdFiles.length} 个 md，${codeTargets.size} 个规则分类，${codeSchemes.size} 个链接前缀，${buttonLabels.length} 个操作按钮，README 功能条目 ${featureZh?.length ?? 0}/${featureEn?.length ?? 0}（中/英），MTU / IPv6 建议文档 ${adviceDocs.length} 篇`
);
