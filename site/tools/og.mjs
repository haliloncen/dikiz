// Renders the social preview image (public/img/og.png, 1200 × 630) and the touch icon (public/img/icon-180.png) with the
// headless Chromium from tests/chrome.mjs. Inputs: public/img/icon.svg, src/config.mjs and the English messages.
// Re-run whenever the name, the tagline or the icon changes:
//
//   node tools/og.mjs
import { readFileSync, writeFileSync } from 'node:fs';
import { launch } from '../tests/chrome.mjs';
import { product, fillProduct } from '../src/config.mjs';

const root = new URL('../', import.meta.url);
const icon = readFileSync(new URL('public/img/icon.svg', root), 'utf8').replace(/<title>.*?<\/title>/, '');
const en = JSON.parse(readFileSync(new URL('src/i18n/messages/en.json', root), 'utf8'));
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;');
const chips = ['.md', '.gd', '.3mf', '.gcode', '.zip', '.csv', '.woff2', '.epub', '.drawio', '.env'];

const og = `<!doctype html><meta charset="utf-8"><style>
  html, body { margin: 0; width: 1200px; height: 630px; overflow: hidden; }
  body { background: radial-gradient(60% 80% at 22% 30%, rgba(255, 181, 71, .26), transparent 70%), radial-gradient(50% 70% at 90% 100%, rgba(139, 123, 255, .22), transparent 70%), #0e0b16;
    color: #f6f2ea; font-family: -apple-system, 'SF Pro Display', system-ui, sans-serif; display: grid; grid-template-columns: 300px 1fr; align-items: center; padding: 0 80px; box-sizing: border-box; }
  .icon svg { width: 240px; height: 240px; filter: drop-shadow(0 30px 50px rgba(0, 0, 0, .55)); }
  h1 { font-size: 104px; line-height: 1; letter-spacing: -.035em; margin: 0 0 18px; font-weight: 800; }
  p { font-size: 40px; line-height: 1.18; margin: 0 0 34px; letter-spacing: -.01em; font-weight: 600; color: rgba(246, 242, 234, .86); max-width: 760px; text-wrap: balance; }
  .chips { display: flex; flex-wrap: wrap; gap: 10px; max-width: 760px; }
  code { font: 600 22px/1 ui-monospace, 'SF Mono', Menlo, monospace; padding: 9px 14px; border-radius: 10px; background: rgba(246, 242, 234, .08); box-shadow: inset 0 0 0 1px rgba(246, 242, 234, .12); }
  code:first-child { background: #ffb547; color: #1e1304; box-shadow: none; }
  .foot { position: absolute; left: 80px; right: 80px; bottom: 40px; display: flex; justify-content: space-between; font-size: 20px; color: rgba(246, 242, 234, .6); font-weight: 600; }
</style>
<div class="icon">${icon}</div>
<div><h1>${esc(product.name)}</h1><p>${esc(fillProduct(en.hero.title))}</p><div class="chips">${chips.map((c) => `<code>${c}</code>`).join('')}</div></div>
<div class="foot"><span>${esc(fillProduct(en.hero.free))} · ${esc(fillProduct(en.hero.private))} · ${esc(fillProduct(en.hero.macos))}</span><span>${esc(new URL(product.site).host)}</span></div>`;

// The touch icon is the icon's tile run out to the edges, without its rounded corners and top edge light: iOS rounds touch
// icons with a mask of its own.
const square = `<!doctype html><style>html, body { margin: 0; } svg { display: block; width: 180px; height: 180px; } .tile { clip-path: none; } .rim { display: none; }</style>${icon}`;

const browser = await launch();
try {
  for (const [html, width, height, out] of [[og, 1200, 630, 'public/img/og.png'], [square, 180, 180, 'public/img/icon-180.png']]) {
    const page = await browser.open(`data:text/html;base64,${Buffer.from(html).toString('base64')}`, { width, height });
    await new Promise((r) => setTimeout(r, 200));
    writeFileSync(new URL(out, root), await page.screenshot());
    await page.close();
    console.log(`wrote ${out} (${width} × ${height})`);
  }
} finally {
  await browser.close();
}
