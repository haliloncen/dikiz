// Generates public/shots/<id>.placeholder.svg for each SHOTS.md screenshot that has no capture yet: a 1600 × 1000 canvas
// (shown at 800 × 500) with a mock Quick Look window titled with the sample file name and the shot id in the middle.
//
//   node tools/shot-placeholders.mjs
//
// Input is the SHOTS.md table (| `id` | title-bar file name | … |). Existing placeholders are left alone even after a
// capture exists; they are generated output and never edited by hand.
import { readFileSync, writeFileSync } from 'node:fs';

const site = new URL('..', import.meta.url);
const rows = [...readFileSync(new URL('SHOTS.md', site), 'utf8').matchAll(/^\| `([a-z0-9-]+)` \| `([^`]+)` \|/gm)].map((m) => ({ id: m[1], title: m[2] }));
if (!rows.length) throw new Error('SHOTS.md lists no shots');

const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const svg = ({ id, title }) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1600 1000" width="1600" height="1000">
  <title>Placeholder for the screenshot ${esc(id)}</title>
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2a2340"/><stop offset="1" stop-color="#17131f"/></linearGradient>
    <radialGradient id="l" cx=".5" cy="0" r=".9"><stop offset="0" stop-color="#ffb547" stop-opacity=".22"/><stop offset="1" stop-color="#ffb547" stop-opacity="0"/></radialGradient>
  </defs>
  <rect width="1600" height="1000" rx="36" fill="url(#g)"/>
  <rect width="1600" height="1000" rx="36" fill="url(#l)"/>
  <path d="M36 0h1528a36 36 0 0 1 36 36v48H0V36A36 36 0 0 1 36 0Z" fill="#ffffff" fill-opacity=".06"/>
  <circle cx="52" cy="42" r="12" fill="#ff5f57"/><circle cx="92" cy="42" r="12" fill="#febc2e"/><circle cx="132" cy="42" r="12" fill="#28c840"/>
  <text x="800" y="52" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, 'Helvetica Neue', Arial, sans-serif" font-size="28" font-weight="600" fill="#f6f2ea" fill-opacity=".72">${esc(title)}</text>
  <rect x="120" y="164" width="1360" height="736" rx="28" fill="none" stroke="#f6f2ea" stroke-opacity=".22" stroke-width="4" stroke-dasharray="18 16"/>
  <g transform="translate(800 470)" fill="none" stroke="#ffb547" stroke-width="10" stroke-linecap="round" stroke-linejoin="round">
    <path d="M-110 0C-75-58-38-80 0-80S75-58 110 0C75 58 38 80 0 80S-75 58-110 0Z"/>
    <circle r="34"/>
  </g>
  <text x="800" y="640" text-anchor="middle" font-family="ui-monospace, 'SF Mono', Menlo, monospace" font-size="40" fill="#f6f2ea" fill-opacity=".85">${esc(id)}</text>
  <text x="800" y="700" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, 'Helvetica Neue', Arial, sans-serif" font-size="28" fill="#f6f2ea" fill-opacity=".5">screenshot placeholder · see SHOTS.md</text>
</svg>
`;

for (const row of rows) writeFileSync(new URL(`public/shots/${row.id}.placeholder.svg`, site), svg(row));
console.log(`wrote ${rows.length} placeholders`);
