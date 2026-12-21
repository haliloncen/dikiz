// Page weight report, run at the end of `npm run build`. For every built page it adds up the HTML, the linked style
// sheets and the scripts together with every chunk they pull in, both as stored in dist/ and gzip-compressed. With
// hundreds of pages across 20 languages the output is grouped by page kind (count, average, heaviest page), followed by
// the total size of the image files. A page whose compressed total exceeds BUDGET is reported; the build still passes.
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, sep } from 'node:path';
import { gzipSync } from 'node:zlib';
import { translations } from '../src/i18n/locales.mjs';

const BUDGET = 64 * 1024; // gzip bytes for one page with all of its CSS and JS

const dist = new URL('../dist/', import.meta.url).pathname;
const files = readdirSync(dist, { recursive: true }).map((name) => join(dist, name)).filter((file) => statSync(file).isFile());

const measured = new Map();
/** [raw bytes, gzip bytes] of a file, computed once and reused by every page that shares it. */
function weigh(file) {
  if (!measured.has(file)) {
    const bytes = readFileSync(file);
    measured.set(file, [bytes.length, gzipSync(bytes).length]);
  }
  return measured.get(file);
}

/** The chunks a built script names: each string literal in it that is a relative path to a .js file present in dist/.
 *  Bundled output only writes such paths in import statements and import() calls, so static and dynamic imports are
 *  both caught, and the existence check keeps any look-alike string out. */
function chunksNamedIn(script) {
  const named = [];
  for (const [, , path] of readFileSync(script, 'utf8').matchAll(/(["'`])(\.\.?\/[^"'`\s]+?\.js)\1/g)) {
    const file = join(dirname(script), path);
    if (existsSync(file)) named.push(file);
  }
  return named;
}

/** The entry scripts plus every chunk reachable from them, each listed once. */
function scriptsLoadedBy(entries) {
  const loaded = new Set();
  const pending = [...entries];
  while (pending.length > 0) {
    const script = pending.pop();
    if (loaded.has(script)) continue;
    loaded.add(script);
    pending.push(...chunksNamedIn(script));
  }
  return loaded;
}

/** Groups an address by page kind, dropping the language prefix and the name of an individual docs page. */
function kind(address) {
  const [first, ...rest] = address.split('/').filter(Boolean);
  const parts = translations.includes(first) ? rest : [first, ...rest].filter(Boolean);
  if (!parts.length) return 'home';
  if (parts[0] === 'docs') return parts.length === 1 ? 'docs home' : 'docs page';
  return parts[0];
}

const kinds = new Map();
for (const page of files.filter((file) => file.endsWith(`${sep}index.html`) || file.endsWith(`${sep}404.html`))) {
  const html = readFileSync(page, 'utf8');
  const address = `/${page.slice(dist.length).replace(/index\.html$/, '')}`;
  const linked = (pattern) => [...html.matchAll(pattern)].map(([, path]) => join(dist, path));
  const scripts = scriptsLoadedBy(linked(/<script\b[^>]*\ssrc="\/([^"]+)"/g));
  const parts = { html: [page], css: linked(/<link rel="stylesheet" href="\/([^"]+)"/g), js: [...scripts] };
  const weight = Object.fromEntries(Object.entries(parts).map(([part, list]) => [part, list.map(weigh).reduce(([a, b], [c, d]) => [a + c, b + d], [0, 0])]));
  const travels = weight.html[1] + weight.css[1] + weight.js[1];
  const group = kinds.get(kind(address)) ?? { pages: 0, sum: { html: [0, 0], css: [0, 0], js: [0, 0] }, heaviest: { address, travels: -1 } };
  group.pages++;
  for (const part of Object.keys(group.sum)) group.sum[part] = group.sum[part].map((n, i) => n + weight[part][i]);
  if (travels > group.heaviest.travels) group.heaviest = { address, travels };
  kinds.set(kind(address), group);
  if (travels > BUDGET) console.warn(`${address}: ${kb(travels)} gzip in total, above the ${kb(BUDGET)} budget`);
}

function kb(bytes) { return `${(bytes / 1024).toFixed(1)} kB`; }
const cell = ([raw, packed], pages) => `${kb(raw / pages)} / ${kb(packed / pages)}`.padStart(19);

console.log('\naverage per page, raw / gzip     html                 css                  js          heaviest page');
for (const [name, { pages, sum, heaviest }] of [...kinds].sort(([a], [b]) => a.localeCompare(b))) {
  console.log(`${`${name} (${pages})`.padEnd(24)}${cell(sum.html, pages)}  ${cell(sum.css, pages)}  ${cell(sum.js, pages)}   ${heaviest.address} ${kb(heaviest.travels)}`);
}
const isImage = /\.(?:avif|jpe?g|png|svg|webp)$/i;
let imageCount = 0, imageBytes = 0;
for (const file of files) {
  if (!isImage.test(file)) continue;
  imageCount++;
  imageBytes += statSync(file).size;
}
console.log(`\nimages (not in the page totals above): ${kb(imageBytes)} on disk across ${imageCount} files`);
