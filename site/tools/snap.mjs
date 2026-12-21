// Saves a PNG of one built page from headless Chromium (tests/chrome.mjs), to look at a layout without a desktop browser.
//
//   node tools/snap.mjs /tr/docs/ -o tr-docs.png
//   node tools/snap.mjs /features/code/ --size 390x844 --scheme light --whole -o code-phone.png
//   node tools/snap.mjs / --run "document.getElementById('pk-tab-zip').click()" --settle 600 -o hero-zip.png
//
// Options: --size WxH (viewport, default 1440x900), --scheme dark|light (default dark), --still (reduced motion),
// --whole (the full height of the page), --run "<js>" (evaluated in the page first), --settle <ms> (pause before the
// capture, default 300), -o <file> (default page.png). The address gets ?capture, so the page shows its final state.
// dist/ is served on 127.0.0.1 (LAYOUT_PORT, default 4331); server and browser are stopped afterwards.
import { writeFileSync } from 'node:fs';
import { parseArgs } from 'node:util';
import { launch, serve } from '../tests/chrome.mjs';

const { values: opts, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    size: { type: 'string', default: '1440x900' },
    scheme: { type: 'string', default: 'dark' },
    still: { type: 'boolean', default: false },
    whole: { type: 'boolean', default: false },
    run: { type: 'string' },
    settle: { type: 'string', default: '300' },
    out: { type: 'string', short: 'o', default: 'page.png' },
  },
});
const [width, height] = opts.size.split('x').map(Number);
if (!(width > 0 && height > 0)) throw new Error(`--size wants WIDTHxHEIGHT, got "${opts.size}"`);
if (!['dark', 'light'].includes(opts.scheme)) throw new Error(`--scheme is dark or light, got "${opts.scheme}"`);
const address = new URL(positionals[0] ?? '/', 'http://local');
address.searchParams.set('capture', '');

const server = await serve();
const browser = await launch();
try {
  const page = await browser.open(`${server.origin}${address.pathname}${address.search}`, { width, height, dark: opts.scheme === 'dark', reduced: opts.still });
  if (opts.run) await page.evaluate(opts.run);
  await new Promise((done) => setTimeout(done, Number(opts.settle)));
  writeFileSync(opts.out, await page.screenshot({ full: opts.whole }));
  console.log(`${opts.out}: ${address.pathname} at ${width}x${height}, ${opts.scheme}`);
  if (page.blocked.length) console.log(`requests refused: ${page.blocked.join(', ')}`);
} finally {
  await browser.close();
  await server.close();
}
