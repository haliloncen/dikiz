// Checks that read src/ directly and need no build: the language files, the type list made from the app's catalog, and
// the product name.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { localeCodes } from '../src/i18n/locales.mjs';
import { product, productVars, fillProduct } from '../src/config.mjs';
import { film, filmId, playerSrc, watchHref } from '../src/data/video.ts';

const site = new URL('../', import.meta.url).pathname;
const run = (...args) => spawnSync(process.execPath, args, { cwd: site, encoding: 'utf8' });

test('scripts/i18n.mjs --check passes: English and Turkish complete, the other languages well formed', () => {
  const r = run('scripts/i18n.mjs', '--check');
  assert.equal(r.status, 0, r.stdout + r.stderr);
});

test('message files and the locale list match one to one, 20 languages', () => {
  const files = readdirSync(new URL('../src/i18n/messages/', import.meta.url)).filter((f) => f.endsWith('.json')).map((f) => f.slice(0, -5));
  assert.deepEqual(files.sort(), [...localeCodes].sort());
  assert.equal(localeCodes.length, 20);
});

test('src/data/types.json is what scripts/types.mjs makes of the app\'s catalog (../Catalog/*.yaml)', () => {
  const r = run('scripts/types.mjs', '--check');
  assert.equal(r.status, 0, r.stdout + r.stderr);
});

test('types.json carries the site\'s fields only, and the build and the tests read it, not the catalog', () => {
  const types = JSON.parse(readFileSync(new URL('../src/data/types.json', import.meta.url), 'utf8'));
  assert.ok(Array.isArray(types) && types.length >= 100, `src/data/types.json has ${types.length} rows`);
  for (const type of types) {
    const extra = Object.keys(type).filter((key) => !['id', 'family', 'extensions', 'names', 'later'].includes(key));
    assert.deepEqual(extra, [], `${type.id}: fields the site does not use`);
  }
  const scripts = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8')).scripts;
  for (const name of ['build', 'check:i18n']) assert.doesNotMatch(scripts[name], /types\.mjs|npm run types/, `npm run ${name} rewrites types.json`);
});

test('the favicon is the icon: public/favicon.svg and public/img/icon.svg are the same file', () => {
  const [icon, favicon] = ['img/icon.svg', 'favicon.svg'].map((path) => readFileSync(new URL(`../public/${path}`, import.meta.url), 'utf8'));
  assert.equal(favicon, icon, 'copy public/img/icon.svg over public/favicon.svg and run node tools/og.mjs');
});

test('the film\'s facts agree: length and ISO duration, the upload day, the posters', () => {
  if (filmId() === null) return;
  const [, minutes, seconds] = film.duration.match(/^PT(?:(\d+)M)?(?:(\d+)S)?$/) ?? [];
  assert.ok(minutes !== undefined || seconds !== undefined, `duration "${film.duration}" is not ISO 8601 like PT1M2S`);
  const total = Number(minutes ?? 0) * 60 + Number(seconds ?? 0);
  assert.equal(film.length, `${Math.floor(total / 60)}:${String(total % 60).padStart(2, '0')}`, 'length and duration differ');
  assert.match(film.uploaded, /^\d{4}-\d{2}-\d{2}$/);
  assert.ok(film.title.trim() !== '' && film.summary.trim() !== '');
  assert.match(film.posterJpeg, /^\/img\/[\w-]+\.jpg$/);
  assert.ok(existsSync(new URL(`../public${film.posterJpeg}`, import.meta.url)), `the poster ${film.posterJpeg} is missing from public/`);
});

test('the product name is defined once and fills every placeholder', () => {
  assert.equal(fillProduct('{app} for macOS {macos}'), `${product.name} for macOS ${product.macos}`);
  assert.equal(fillProduct('{tap} {group} {bundle} {version}'), `${product.tap} ${product.group} ${product.bundle} ${product.version}`);
  assert.deepEqual(Object.keys(productVars).sort(), ['app', 'bundle', 'group', 'macos', 'tap', 'version']);
  // texts write {app}, never the name, so renaming the product stays a one-line change in src/config.mjs
  const sources = ['src/i18n/messages', 'src/content/docs/en', 'src/content/docs/tr'];
  for (const dir of sources) {
    for (const file of readdirSync(new URL(`../${dir}/`, import.meta.url), { recursive: true }).filter((f) => /\.(json|md)$/.test(f))) {
      const text = readFileSync(new URL(`../${dir}/${file}`, import.meta.url), 'utf8');
      assert.ok(!text.includes(product.name), `${dir}/${file}: spells out ${product.name}; write {app}`);
    }
  }
});

test('src/data/video.ts: an empty id hides the film, a wrong one stops the build, the player is the no-cookie host', () => {
  const base = { ...film, youtubeId: '' };
  assert.equal(filmId(base), null);
  assert.equal(filmId({ ...base, youtubeId: '  ' }), null);
  assert.equal(filmId({ ...base, youtubeId: 'dQw4w9WgXcQ' }), 'dQw4w9WgXcQ');
  for (const wrong of ['short', 'https://youtu.be/dQw4w9WgXcQ', 'dQw4w9WgXcQ?t=1', 'dQw4w9WgXc!']) {
    assert.throws(() => filmId({ ...base, youtubeId: wrong }), /is not a YouTube id/, `"${wrong}" was taken as an id`);
  }
  const player = new URL(playerSrc('dQw4w9WgXcQ', 'pt-BR'));
  assert.equal(player.origin, 'https://www.youtube-nocookie.com');
  assert.equal(player.pathname, '/embed/dQw4w9WgXcQ');
  assert.equal(player.searchParams.get('autoplay'), '1');
  assert.equal(player.searchParams.get('hl'), 'pt-BR');
  assert.equal(watchHref('dQw4w9WgXcQ'), 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
  // the committed value: a film needs its poster, and the id is set in one place
  assert.match(film.poster, /^\/img\/[\w-]+\.webp$/);
  assert.ok(existsSync(new URL(`../public${film.poster}`, import.meta.url)), `the poster ${film.poster} is missing from public/`);
  assert.equal(typeof film.youtubeId, 'string');
});
