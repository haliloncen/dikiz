// Drives a headless Chromium over the DevTools protocol with Node built-ins only (WebSocket, http, zlib). The binary comes
// from CHROME=<path> or from Playwright's headless-shell cache under ~/Library/Caches; nothing gets installed. dist/ is
// served from 127.0.0.1 (LAYOUT_PORT, default 4331) and requests for any other host are refused. Shared by
// tests/layout.test.mjs and tools/snap.mjs; pixels() decodes the PNG captures.
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync } from 'node:fs';
import { tmpdir, homedir } from 'node:os';
import { extname, join, normalize } from 'node:path';
import { inflateSync } from 'node:zlib';

export const dist = new URL('../dist/', import.meta.url).pathname;

/** Path of the Chromium binary to drive, or null if there is none. */
export function chromePath() {
  if (process.env.CHROME) return existsSync(process.env.CHROME) ? process.env.CHROME : null;
  const cache = join(homedir(), 'Library/Caches/ms-playwright');
  if (!existsSync(cache)) return null;
  for (const dir of readdirSync(cache).filter((d) => d.startsWith('chromium_headless_shell-')).sort().reverse()) {
    const bin = join(cache, dir, 'chrome-headless-shell-mac-arm64', 'chrome-headless-shell');
    if (existsSync(bin)) return bin;
  }
  return null;
}

const types = { '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png', '.webp': 'image/webp', '.txt': 'text/plain' };

/** A static file server for dist/: a directory answers with its index.html, a missing file with 404.html and status 404. */
export function serve(port = Number(process.env.LAYOUT_PORT ?? 4331)) {
  const server = createServer((req, res) => {
    const path = normalize(decodeURIComponent(new URL(req.url, 'http://x').pathname)).replace(/^(\.\.[/\\])+/, '');
    let file = join(dist, path);
    if (existsSync(file) && statSync(file).isDirectory()) file = join(file, 'index.html');
    const found = existsSync(file) && statSync(file).isFile();
    const body = readFileSync(found ? file : join(dist, '404.html'));
    res.writeHead(found ? 200 : 404, { 'content-type': types[extname(found ? file : '.html')] ?? 'application/octet-stream' });
    res.end(body);
  });
  return new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(port, '127.0.0.1', () => resolve({ origin: `http://127.0.0.1:${port}`, close: () => new Promise((r) => server.close(r)) }));
  });
}

/** Launches Chromium and returns { open, close }; an opened page can evaluate code, capture PNGs and move the mouse. */
export async function launch() {
  const bin = chromePath();
  if (!bin) throw new Error('no Chromium found (set CHROME)');
  const profile = mkdtempSync(join(process.env.SCRATCH ?? tmpdir(), 'dikiz-chrome-'));
  const proc = spawn(bin, ['--headless', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--no-first-run', '--no-default-browser-check', '--hide-scrollbars', '--force-color-profile=srgb', '--font-render-hinting=none', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
  let stderr = '';
  proc.stderr.on('data', (d) => (stderr += d));
  const portFile = join(profile, 'DevToolsActivePort');
  for (let i = 0; i < 200 && !existsSync(portFile); i++) await new Promise((r) => setTimeout(r, 50));
  if (!existsSync(portFile)) { proc.kill(); throw new Error(`Chromium did not start: ${stderr.slice(0, 500)}`); }
  const [port, path] = readFileSync(portFile, 'utf8').trim().split('\n');
  const ws = new WebSocket(`ws://127.0.0.1:${port}${path}`);
  await new Promise((resolve, reject) => { ws.onopen = resolve; ws.onerror = reject; });
  let next = 0;
  const pending = new Map(), waiters = [], listeners = [];
  ws.onmessage = (e) => {
    const msg = JSON.parse(e.data);
    if (msg.id !== undefined) {
      const p = pending.get(msg.id);
      pending.delete(msg.id);
      if (msg.error) p?.reject(new Error(`${p.method}: ${msg.error.message}`)); else p?.resolve(msg.result);
    } else {
      for (const l of listeners) if (l.method === msg.method && l.session === msg.sessionId) l.fn(msg.params);
      for (const w of [...waiters]) if (w.method === msg.method && w.session === msg.sessionId) { waiters.splice(waiters.indexOf(w), 1); w.resolve(msg.params); }
    }
  };
  const send = (method, params = {}, sessionId) => new Promise((resolve, reject) => {
    const id = ++next;
    pending.set(id, { resolve, reject, method });
    ws.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
  });
  const once = (method, session) => new Promise((resolve) => waiters.push({ method, session, resolve }));
  const on = (method, session, fn) => listeners.push({ method, session, fn });

  /** A new tab with the given viewport and emulated media: colour scheme, reduced motion, and any extra features such
   *  as prefers-reduced-transparency. Requests to other origins fail. */
  async function open(url, { width = 1440, height = 900, dark = true, reduced = false, media = [] } = {}) {
    const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
    const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
    const s = (method, params) => send(method, params, sessionId);
    await s('Page.enable');
    await s('Fetch.enable', { patterns: [{ urlPattern: '*' }] });
    const blocked = [];
    const origin = new URL(url).origin;
    // the local server and data: URLs go through; anything else is failed and recorded in `blocked`
    on('Fetch.requestPaused', sessionId, (ev) => {
      if (ev.request.url.startsWith(origin) || ev.request.url.startsWith('data:')) s('Fetch.continueRequest', { requestId: ev.requestId }).catch(() => {});
      else { blocked.push(ev.request.url); s('Fetch.failRequest', { requestId: ev.requestId, errorReason: 'BlockedByClient' }).catch(() => {}); }
    });
    await s('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false });
    await s('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: dark ? 'dark' : 'light' }, { name: 'prefers-reduced-motion', value: reduced ? 'reduce' : 'no-preference' }, ...media] });
    const loaded = once('Page.loadEventFired', sessionId);
    await s('Page.navigate', { url });
    await loaded;
    const evaluate = async (expression) => {
      const r = await s('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
      if (r.exceptionDetails) throw new Error(`in the page: ${r.exceptionDetails.exception?.description ?? r.exceptionDetails.text}`);
      return r.result.value;
    };
    /** A PNG of the viewport, of the whole document (full), or of a clip rectangle in document coordinates (a window
     *  position plus the scroll offset). */
    const screenshot = async ({ full = false, clip } = {}) => {
      if (full) {
        const h = await evaluate('document.documentElement.scrollHeight');
        await s('Emulation.setDeviceMetricsOverride', { width, height: Math.min(h, 16000), deviceScaleFactor: 1, mobile: false });
        await new Promise((r) => setTimeout(r, 150));
      }
      const { data } = await s('Page.captureScreenshot', { format: 'png', ...(clip ? { clip: { ...clip, scale: 1 } } : {}) });
      return Buffer.from(data, 'base64');
    };
    /** A real mouse move to window coordinates, so that pointer events fire and :hover applies. */
    const mouse = (x, y) => s('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y, pointerType: 'mouse' });
    return { evaluate, screenshot, mouse, blocked, close: () => send('Target.closeTarget', { targetId }) };
  }

  async function close() {
    const exited = new Promise((r) => (proc.exitCode !== null || proc.signalCode !== null ? r() : proc.once('exit', r)));
    send('Browser.close').catch(() => { /* the browser has exited already */ });
    const late = setTimeout(() => proc.kill('SIGKILL'), 10_000);
    await exited;                                      // it may exit without an answer, so wait for the process only
    clearTimeout(late);
    ws.close();
    rmSync(profile, { recursive: true, force: true });
  }
  return { open, close };
}

/** Decodes a PNG from screenshot() (8-bit RGB or RGBA, no interlacing) into { width, height, rgb(x, y) }. */
export function pixels(png) {
  let at = 8, width = 0, height = 0, channels = 0;
  const data = [];
  while (at < png.length) {
    const length = png.readUInt32BE(at), kind = png.toString('latin1', at + 4, at + 8), body = png.subarray(at + 8, at + 8 + length);
    if (kind === 'IHDR') {
      width = body.readUInt32BE(0); height = body.readUInt32BE(4);
      channels = { 2: 3, 6: 4 }[body[9]] ?? 0;
      if (body[8] !== 8 || !channels || body[12] !== 0) throw new Error('pixels(): only 8-bit RGB or RGBA PNGs without interlacing');
    } else if (kind === 'IDAT') data.push(body);
    else if (kind === 'IEND') break;
    at += 12 + length;
  }
  const raw = inflateSync(Buffer.concat(data)), stride = width * channels, out = Buffer.alloc(stride * height);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (stride + 1)], line = y * (stride + 1) + 1, row = y * stride;
    for (let x = 0; x < stride; x++) {
      const left = x >= channels ? out[row + x - channels] : 0, up = y ? out[row - stride + x] : 0;
      const corner = x >= channels && y ? out[row - stride + x - channels] : 0;
      let guess = 0;
      if (filter === 1) guess = left;
      else if (filter === 2) guess = up;
      else if (filter === 3) guess = (left + up) >> 1;
      else if (filter === 4) {
        const p = left + up - corner, pl = Math.abs(p - left), pu = Math.abs(p - up), pc = Math.abs(p - corner);
        guess = pl <= pu && pl <= pc ? left : pu <= pc ? up : corner;
      }
      out[row + x] = (raw[line + x] + guess) & 255;
    }
  }
  return { width, height, rgb: (x, y) => { const i = y * stride + x * channels; return [out[i], out[i + 1], out[i + 2]]; } };
}
