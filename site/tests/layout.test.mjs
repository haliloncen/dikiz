// Checks that need a real rendering engine: the built pages are opened in headless Chromium (tests/chrome.mjs) and
// measured. Layout at several widths, the docs page list on small screens, keyboard use of the hero tabs, the look
// switch, text contrast on the header glass, the search dropdown's stacking, opaque surfaces under the accessibility
// settings, glass that never animates its blur, a backlight that stops, and the pointer glow. Without dist/ or a
// Chromium binary everything here is skipped. dist/ is served on 127.0.0.1 (LAYOUT_PORT, default 4331); the server and
// the browser are shut down when the file finishes.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { chromePath, dist, launch, pixels, serve } from './chrome.mjs';

const skip = !existsSync(join(dist, 'index.html')) ? 'needs a built site in dist/ (npm run build)' : !chromePath() ? 'needs a Chromium binary (CHROME=<path>)' : false;
const widths = [1440, 1024, 768, 390, 320];
const langs = ['', '/tr', '/ja'];
const paths = ['/', '/features/3d-printing/', '/changelog/', '/about/', '/docs/', '/docs/file-types/', '/docs/enable-extensions/', '/docs/troubleshooting/'];

let server, browser;
before(async () => { if (!skip) { server = await serve(); browser = await launch(); } });
after(async () => { await browser?.close(); await server?.close(); });

// Runs inside the page: geometry of the header bar and its controls, anything wider than the window, broken images.
const measure = `(() => {
  const box = (el) => { const r = el.getBoundingClientRect(); return { l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width, h: r.height }; };
  const shown = (el) => { const s = getComputedStyle(el); const r = el.getBoundingClientRect(); return s.display !== 'none' && s.visibility !== 'hidden' && r.width > 0 && r.height > 0; };
  const bar = document.querySelector('.masthead .strip');
  const parts = [...bar.querySelectorAll('.strip-home, .strip-places a, .strip-tools > *')].filter(shown).map((el) => ({ name: el.className || el.tagName, ...box(el) }));
  // name a few elements that reach past the right edge, so a failure says where to look
  const wide = [...document.querySelectorAll('body *')].filter((el) => shown(el) && el.getBoundingClientRect().right > innerWidth + 1 && !el.closest('.scroller, pre, .files'))
    .slice(0, 5).map((el) => el.tagName.toLowerCase() + '.' + [...el.classList].join('.') + ' ' + Math.round(el.getBoundingClientRect().right));
  const images = [...document.images].filter((img) => img.loading !== 'lazy' || img.complete).filter((img) => img.complete && img.naturalWidth === 0).map((img) => img.src);
  return { scroll: document.documentElement.scrollWidth, inner: innerWidth, bar: box(bar), parts, wide, images };
})()`;

test('at five widths and in three languages: no sideways scroll, header controls inside the bar and apart, images decode, no foreign requests', { skip, timeout: 240000 }, async () => {
  const problems = [];
  for (const lang of langs) {
    for (const path of paths) {
      for (const width of widths) {
        const url = `${server.origin}${lang}${path}`;
        const page = await browser.open(url, { width, height: 900 });
        try {
          const m = await page.evaluate(measure);
          const where = `${lang}${path} at ${width}`;
          if (m.scroll > m.inner + 1) problems.push(`${where}: scrollWidth ${m.scroll} exceeds the window; past the edge: ${m.wide.join(', ')}`);
          for (const p of m.parts) {
            if (p.l < m.bar.l - 0.5 || p.r > m.bar.r + 0.5 || p.t < m.bar.t - 0.5 || p.b > m.bar.b + 0.5) problems.push(`${where}: ${p.name} reaches outside the bar`);
          }
          for (let i = 0; i < m.parts.length; i++) {
            for (let j = i + 1; j < m.parts.length; j++) {
              const a = m.parts[i], b = m.parts[j];
              if (a.l < b.r - 0.5 && b.l < a.r - 0.5 && a.t < b.b - 0.5 && b.t < a.b - 0.5) problems.push(`${where}: ${a.name} and ${b.name} collide`);
            }
          }
          if (m.images.length) problems.push(`${where}: images that failed to decode: ${m.images.join(', ')}`);
          if (page.blocked.length) problems.push(`${where}: requests to other hosts: ${page.blocked.join(', ')}`);
        } finally {
          await page.close();
        }
      }
    }
  }
  assert.deepEqual(problems, []);
});

test('docs page list: behind its toggle at 880 px and narrower, beside the text above that, and the toggle opens it', { skip, timeout: 60000 }, async () => {
  for (const [width, folded] of [[1440, false], [1024, false], [768, true], [390, true]]) {
    const page = await browser.open(`${server.origin}/tr/docs/settings/`, { width, height: 900 });
    try {
      const state = () => page.evaluate(`(() => {
        const list = document.getElementById('docs-contents'), btn = document.querySelector('.contents-button');
        const shown = (el) => el.getBoundingClientRect().height > 0 && getComputedStyle(el).visibility !== 'hidden' && getComputedStyle(el).display !== 'none';
        const side = document.querySelector('.shelf').getBoundingClientRect(), main = document.querySelector('.reading').getBoundingClientRect();
        return { list: shown(list), button: shown(btn), expanded: btn.getAttribute('aria-expanded'), overlap: side.bottom > main.top + 1 && side.right > main.left + 1 };
      })()`);
      const s = await state();
      assert.equal(s.list, !folded, `${width} px: page list visible = ${s.list}`);
      assert.equal(s.button, folded, `${width} px: toggle visible = ${s.button}`);
      assert.ok(!s.overlap, `${width} px: the sidebar overlaps the reading column`);
      if (folded) {
        await page.evaluate(`document.querySelector('.contents-button').click()`);
        await new Promise((r) => setTimeout(r, 400));
        const open = await state();
        assert.equal(open.expanded, 'true', `${width} px: aria-expanded did not turn true after a click on the toggle`);
        assert.ok(open.list, `${width} px: the page list stays hidden after a click on the toggle`);
      }
    } finally {
      await page.close();
    }
  }
});

test('hero file tabs follow the ARIA tabs keyboard pattern: arrows, Home, End and wrap-around', { skip, timeout: 60000 }, async () => {
  const page = await browser.open(`${server.origin}/`, { width: 1280, height: 900, reduced: true });
  try {
    const press = (key) => page.evaluate(`(() => { const el = document.activeElement; el.dispatchEvent(new KeyboardEvent('keydown', { key: '${key}', bubbles: true, cancelable: true })); })()`);
    const now = () => page.evaluate(`(() => {
      const tab = document.querySelector('#peek [role=tab][aria-selected=true]');
      const panes = [...document.querySelectorAll('#peek [role=tabpanel]')].filter((p) => !p.hidden).map((p) => p.id);
      return { tab: tab.id, focus: document.activeElement.id, panes };
    })()`);
    await page.evaluate(`document.getElementById('pk-tab-md').focus()`);
    assert.deepEqual(await now(), { tab: 'pk-tab-md', focus: 'pk-tab-md', panes: ['pk-md'] }, 'state with focus on the first tab');
    await press('ArrowDown');
    assert.deepEqual(await now(), { tab: 'pk-tab-gd', focus: 'pk-tab-gd', panes: ['pk-gd'] }, 'state after ArrowDown');
    await press('End');
    assert.deepEqual(await now(), { tab: 'pk-tab-key', focus: 'pk-tab-key', panes: ['pk-key'] }, 'state after End');
    await press('Home');
    assert.deepEqual(await now(), { tab: 'pk-tab-md', focus: 'pk-tab-md', panes: ['pk-md'] }, 'state after Home');
    await press('ArrowUp');
    assert.equal((await now()).tab, 'pk-tab-key', 'ArrowUp on the first tab should move to the last one');
  } finally {
    await page.close();
  }
});

test('choosing Light in the header switches the palette and stores the choice', { skip, timeout: 60000 }, async () => {
  const page = await browser.open(`${server.origin}/`, { width: 1280, height: 900, dark: true });
  try {
    const look = () => page.evaluate(`[document.documentElement.dataset.shade, getComputedStyle(document.documentElement).getPropertyValue('--bg').trim()]`);
    const [dark, darkBg] = await look();
    assert.equal(dark, 'dark', 'a dark system did not give data-shade="dark"');
    assert.equal(darkBg, '#0e0b16', '--bg is not the dark ground');
    await page.evaluate(`document.querySelector('.look input[value="light"]').click()`);
    const [light, lightBg] = await look();
    assert.equal(light, 'light', 'the Light radio did not set data-shade="light"');
    assert.equal(lightBg, '#f7f3ea', '--bg is not the light ground');
    const stored = await page.evaluate(`localStorage.getItem(document.documentElement.dataset.storage)`);
    assert.equal(stored, 'light', 'the choice was not written to localStorage');
  } finally {
    await page.close();
  }
});

// WCAG 2 contrast ratio between two sRGB colours given as 0–255 channels.
const linear = (c) => ((c /= 255) <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const luminance = ([r, g, b]) => 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
const contrast = (a, b) => { const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x); return (hi + 0.05) / (lo + 0.05); };
const frame = `new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)))`;

test('header link text keeps at least 4.5:1 against every backdrop pixel while the page scrolls', { skip, timeout: 240000 }, async () => {
  // The glass blurs and saturates whatever passes beneath it: amber buttons, screenshots, cards. The labels are made
  // transparent, the bar is captured at each scroll position, and the label colour is composited over every captured
  // pixel inside each label's box to find its weakest contrast.
  const problems = [];
  let frames = 0, words = 0;
  for (const [path, width, dark] of [['/', 1024, true], ['/', 1440, true], ['/', 1024, false], ['/features/3d-printing/', 1440, true], ['/features/3d-printing/', 1440, false], ['/docs/install/', 1024, true]]) {
    const page = await browser.open(`${server.origin}${path}?capture`, { width, height: 900, dark });
    try {
      const where = `${path} at ${width} ${dark ? 'dark' : 'light'}`;
      const setup = await page.evaluate(`(() => {
        const bar = document.querySelector('.masthead .strip').getBoundingClientRect();
        const shown = (el) => { const s = getComputedStyle(el), r = el.getBoundingClientRect(); return s.display !== 'none' && s.visibility !== 'hidden' && r.width > 0 && r.right <= innerWidth; };
        const text = [...document.querySelectorAll('.strip-places a, .language-now')].filter(shown).map((el) => {
          const s = getComputedStyle(el), r = el.getBoundingClientRect();
          const pad = (k) => parseFloat(s[k]) || 0;
          return { name: el.textContent.trim(), color: s.color,
            l: r.left + pad('paddingLeft') - bar.left, r: r.right - pad('paddingRight') - bar.left,
            t: r.top + pad('paddingTop') - bar.top, b: r.bottom - pad('paddingBottom') - bar.top };
        });
        const hide = document.createElement('style');
        hide.textContent = '.strip-places a, .language-now { color: transparent !important; }';
        document.head.append(hide);
        return { bar: { x: Math.round(bar.left), y: Math.round(bar.top), width: Math.round(bar.width), height: Math.round(bar.height) }, text, height: document.documentElement.scrollHeight };
      })()`);
      assert.ok(setup.text.length >= 2, `${where}: fewer than two header labels to measure`);
      // 10 px steps over the first 1500 px, where the tall amber buttons pass (46–52 px against a 58 px bar), 30 px after
      for (let y = 0; y <= setup.height - 900; y += y < 1500 ? 10 : 30) {
        // behavior 'instant' overrides the page's smooth scrolling; a capture mid-glide would show the wrong spot
        const at = await page.evaluate(`(scrollTo({ top: ${y}, behavior: 'instant' }), ${frame}.then(() => scrollY))`);
        assert.ok(Math.abs(at - y) <= 1, `${where}: scrollY is ${at} after scrolling to ${y}`);
        // clip coordinates are document coordinates, so the fixed bar sits at its window position plus scrollY
        const shot = pixels(await page.screenshot({ clip: { ...setup.bar, y: setup.bar.y + at } }));
        frames++;
        for (const w of setup.text) {
          const [r, g, b, a = 1] = w.color.match(/[\d.]+/g).map(Number);
          let worst = Infinity, ground;
          for (let py = Math.ceil(w.t) + 1; py < Math.floor(w.b) - 1; py++) {
            for (let px = Math.ceil(w.l) + 1; px < Math.floor(w.r) - 1; px++) {
              const under = shot.rgb(px, py);
              const ink = [r, g, b].map((c, i) => a * c + (1 - a) * under[i]);
              const ratio = contrast(ink, under);
              if (ratio < worst) { worst = ratio; ground = under; }
            }
          }
          words++;
          if (worst < 4.5) problems.push(`${where} at scrollY ${y}: "${w.name}" only ${worst.toFixed(2)}:1 on rgb(${ground.join(', ')})`);
        }
      }
    } finally {
      await page.close();
    }
  }
  assert.ok(frames > 100, `${frames} frames sampled; more than 100 expected`);
  assert.deepEqual(problems.slice(0, 20), [], `${problems.length} of ${words} label samples under 4.5:1`);
});

test('the search dropdown paints above the code blocks and cards beneath it', { skip, timeout: 60000 }, async () => {
  const problems = [];
  for (const [path, width, query] of [['/docs/uninstall/', 760, 'the'], ['/docs/uninstall/', 1440, 'the'], ['/tr/docs/uninstall/', 760, 've'], ['/docs/troubleshooting/', 1440, 'the']]) {
    const page = await browser.open(`${server.origin}${path}`, { width, height: 900 });
    try {
      const r = await page.evaluate(`(async () => {
        const q = document.getElementById('lookup');
        q.focus(); q.value = ${JSON.stringify(query)}; q.dispatchEvent(new Event('input', { bubbles: true }));
        const pop = document.querySelector('.lookup-panel');
        for (let i = 0; i < 50 && (pop.hidden || !pop.querySelector('a')); i++) await new Promise((r) => setTimeout(r, 50));
        if (pop.hidden || !pop.querySelector('a')) return { none: true };
        const p = pop.getBoundingClientRect(), code = [...document.querySelectorAll('.codebox, .card, pre')].filter((el) => {
          const c = el.getBoundingClientRect(); return c.left < p.right && p.left < c.right && c.top < p.bottom && p.top < c.bottom;
        }).length;
        const covered = [];
        for (let y = p.top + 6; y < Math.min(p.bottom, innerHeight) - 4; y += 12) {
          for (let x = p.left + 6; x < Math.min(p.right, innerWidth) - 4; x += 24) {
            const el = document.elementFromPoint(x, y);
            if (el && !pop.contains(el)) covered.push(el.tagName.toLowerCase() + (el.className ? '.' + String(el.className).split(' ').join('.') : ''));
          }
        }
        return { covered: [...new Set(covered)], n: covered.length, code };
      })()`);
      const where = `${path} at ${width}`;
      if (r.none) problems.push(`${where}: no results appeared`);
      else {
        if (!r.code) problems.push(`${where}: no code block or card lies under the dropdown, so nothing was tested`);
        if (r.n) problems.push(`${where}: ${r.n} sample points hit ${r.covered.join(', ')} instead of the dropdown`);
      }
    } finally {
      await page.close();
    }
  }
  assert.deepEqual(problems, []);
});

test('with reduced transparency, more contrast or forced colors every surface is opaque and unblurred, hovered as well', { skip, timeout: 120000 }, async () => {
  const problems = [];
  const media = { rt: [{ name: 'prefers-reduced-transparency', value: 'reduce' }], contrast: [{ name: 'prefers-contrast', value: 'more' }], forced: [{ name: 'forced-colors', value: 'active' }] };
  for (const [name, features] of Object.entries(media)) {
    for (const dark of [true, false]) {
      for (const [path, hover] of [['/', '.fam'], ['/', '.hero-actions .chrome-glass'], ['/features/3d-printing/', '.feat-more .sheen-pill'], ['/docs/install/', '.pager-link'], ['/changelog/', null], ['/about/', null]]) {
        const page = await browser.open(`${server.origin}${path}`, { width: 1440, height: 900, dark, media: features });
        const where = `${name} ${dark ? 'dark' : 'light'} ${path}${hover ? ` (${hover} hovered)` : ''}`;
        try {
          assert.ok(await page.evaluate(`matchMedia('(${features[0].name}: ${features[0].value})').matches`), `${where}: the emulated media feature does not match`);
          if (hover) {
            const at = await page.evaluate(`(async () => {
              const el = document.querySelector(${JSON.stringify(hover)}); el.scrollIntoView({ block: 'center', behavior: 'instant' });
              await ${frame}; const r = el.getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2];
            })()`);
            await page.mouse(...at);
            await page.evaluate(frame);
            if (!(await page.evaluate(`document.querySelector(${JSON.stringify(hover)}).matches(':hover')`))) problems.push(`${where}: could not put the pointer over ${hover}`);
          }
          const seen = await page.evaluate(`(() => [...document.querySelectorAll('.chrome-glass, .card, .sheen-pill')].map((el) => {
            const s = getComputedStyle(el), alpha = s.backgroundColor.match(/[\\d.]+/g).map(Number)[3] ?? 1;
            return { el: el.tagName.toLowerCase() + '.' + [...el.classList].join('.'), image: s.backgroundImage, alpha, blur: s.backdropFilter, light: el.hasAttribute('data-glow') && getComputedStyle(el, '::after').display !== 'none' };
          }))()`);
          if (!seen.length) problems.push(`${where}: the page has no glass, card or pill`);
          for (const s of seen) {
            if (s.image !== 'none' || s.alpha < 1) problems.push(`${where}: ${s.el} still translucent (${s.image}, alpha ${s.alpha})`);
            if (s.blur !== 'none') problems.push(`${where}: ${s.el} backdrop-filter is ${s.blur}`);
            if (name !== 'rt' && s.light) problems.push(`${where}: ${s.el} still shows the pointer glow`);
          }
        } finally {
          await page.close();
        }
      }
    }
  }
  assert.deepEqual(problems, []);
});

test('live pages: no glass transitions a filter, and the backlight animates a bounded number of times', { skip, timeout: 60000 }, async () => {
  const problems = [];
  for (const path of ['/', '/features/3d-printing/', '/docs/install/']) {
    const page = await browser.open(`${server.origin}${path}`, { width: 1440, height: 900 });
    try {
      const r = await page.evaluate(`(() => {
        document.getElementById('languages')?.showPopover();
        const glass = [...document.querySelectorAll('body *')].filter((el) => getComputedStyle(el).backdropFilter !== 'none').map((el) => {
          const s = getComputedStyle(el), props = s.transitionProperty.split(/,\\s*/), times = s.transitionDuration.split(/,\\s*/).map(parseFloat);
          const moving = props.filter((p, i) => times[i % times.length] > 0 && (p === 'all' || p.includes('filter')));
          return { el: el.tagName.toLowerCase() + '.' + [...el.classList].join('.'), moving };
        });
        const host = document.querySelector('.backlit');
        const lights = host ? ['::before', '::after'].map((part) => { const s = getComputedStyle(host, part); return { part, name: s.animationName, count: s.animationIterationCount }; }) : [];
        return { glass, lights };
      })()`);
      if (r.glass.length < 2) problems.push(`${path}: under two blurred elements, too few for the check to mean anything`);
      for (const g of r.glass) if (g.moving.length) problems.push(`${path}: ${g.el} transitions ${g.moving.join(', ')}`);
      if (!r.lights.length) problems.push(`${path}: no .backlit element to inspect`);
      for (const l of r.lights) {
        if (l.name === 'none') problems.push(`${path}: backlight ${l.part} has no animation although motion is allowed`);
        if (l.count === 'infinite' || !(Number(l.count) <= 2)) problems.push(`${path}: backlight ${l.part} runs ${l.count} times, at most 2 allowed`);
      }
    } finally {
      await page.close();
    }
  }
  assert.deepEqual(problems, []);
});

test('pointer glow: only the hovered box gets .lit and --gx/--gy, and it clears when the pointer leaves', { skip, timeout: 60000 }, async () => {
  const page = await browser.open(`${server.origin}/`, { width: 1440, height: 900 });
  try {
    const at = await page.evaluate(`(async () => {
      document.getElementById('families').scrollIntoView({ behavior: 'instant' });
      await ${frame};
      const r = document.querySelector('.fam').getBoundingClientRect(); return [Math.round(r.left + 40), Math.round(r.top + 30), Math.round(r.left), Math.round(r.top)];
    })()`);
    const state = () => page.evaluate(`[...document.querySelectorAll('[data-glow]')].map((el) => ({ el: el.className, lit: el.classList.contains('lit'), x: el.style.getPropertyValue('--gx'), y: el.style.getPropertyValue('--gy') }))`);
    await page.mouse(at[0], at[1]);
    await page.mouse(at[0] + 10, at[1] + 6);
    await page.evaluate(frame);
    const on = await state();
    const card = on.find((b) => b.el.includes('fam'));
    assert.ok(card.lit, 'the card under the pointer lacks .lit');
    assert.equal(card.x, `${at[0] + 10 - at[2]}px`, '--gx does not match the pointer\'s x offset in the card');
    assert.equal(card.y, `${at[1] + 6 - at[3]}px`, '--gy does not match the pointer\'s y offset in the card');
    const others = on.filter((b) => b !== card);
    assert.ok(others.length >= 3, 'fewer than three other [data-glow] boxes to compare');
    assert.deepEqual(others.filter((b) => b.lit || b.x || b.y).map((b) => b.el), [], 'boxes away from the pointer got .lit or --gx/--gy');
    await page.mouse(8, 450);
    await page.evaluate(frame);
    assert.deepEqual((await state()).filter((b) => b.lit).map((b) => b.el), [], '.lit stayed on after the pointer moved away');
  } finally {
    await page.close();
  }
});
