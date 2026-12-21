// Checks on the finished site in dist/, read as plain files with no browser; until `npm run build` has produced dist/
// they are skipped. Covered here: every page in every language and how unfinished languages fall back to English,
// page metadata, links, the install section, the glass fallbacks written in the style sheets, pictures and
// screenshots, the file-type tables and the docs search indexes (README, "Tests").
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { join, parse } from 'node:path';
import { allRules, attributesOf, between, built, builtFiles, declared, defaultLocale, dist, docAddress, htmlAt, parseCss, pictureSize, rulesUnder, siteCss } from './built.mjs';
import { homeHref, localeCodes, localeOf } from '../src/i18n/locales.mjs';
import { phrases } from '../src/i18n/phrases.mjs';
import { families, released } from '../src/data/families.mjs';
import { product, appcastHref, diskImage, downloadHref, licence, releasesHref } from '../src/config.mjs';
import { embedHref, film as filmFacts, filmId, playerSrc, watchHref } from '../src/data/video.ts';

const skip = built ? false : 'needs a built site in dist/ (npm run build)';
const siteAddress = product.site.replace(/\./g, '\\.');

const messageFile = (lang) => JSON.parse(readFileSync(new URL(`../src/i18n/messages/${lang}.json`, import.meta.url), 'utf8'));
const textPaths = (lang) => [...phrases(messageFile(lang))].map(([path]) => path);
const docsSource = new URL('../src/content/docs/', import.meta.url).pathname;
/** Slugs of the English docs files (file name minus .md); "index" is the docs home. */
const docsInEnglish = () => readdirSync(join(docsSource, defaultLocale)).flatMap((file) => {
  const { name, ext } = parse(file);
  return ext === '.md' ? [name] : [];
});

/** Languages that translate every English message and every English docs page, so none of their pages falls back. */
function completeLanguages() {
  const english = textPaths(defaultLocale), slugs = docsInEnglish();
  return localeCodes.filter((lang) => {
    if (lang === defaultLocale) return true;
    const own = new Set(textPaths(lang));
    return english.every((path) => own.has(path)) && slugs.every((slug) => existsSync(join(docsSource, lang, `${slug}.md`)));
  });
}
/** Every address one language builds: home, one page per family, changelog, about, and each docs page. */
const addressesOf = (lang) => {
  const home = homeHref(lang);
  return [home, ...families.map((family) => `${home}features/${family}/`), `${home}changelog/`, `${home}about/`, ...docsInEnglish().map((slug) => docAddress(lang, slug))];
};
/** [language, address] for every page of the given languages. */
const pagesOf = (langs) => langs.flatMap((lang) => addressesOf(lang).map((address) => [lang, address]));
const htmlFiles = () => builtFiles().filter((file) => file.endsWith('.html'));
const cssFiles = () => builtFiles().filter((file) => file.endsWith('.css'));
const read = (file) => readFileSync(join(dist, file), 'utf8');
/** BCP 47 form of a locale code, as lang and hreflang carry it (pt-br → pt-BR). */
const htmlLang = (code) => localeOf(code).tag;
/** The hreflang values of a page's <link rel="alternate"> elements, in document order. */
const hreflangsOf = (html) => [...html.matchAll(/<link\b[^>]*>/g)]
  .map(([tag]) => attributesOf(tag))
  .filter((link) => link.rel === 'alternate' && link.hreflang)
  .map((link) => link.hreflang);

/** The product names src/data/caps.ts keeps in English capitals. */
const productNames = ['Quick Look', 'Finder', 'GitHub'];

test('dist/ holds home, feature, changelog, about and all docs pages for each language, and no docs file is an orphan', { skip }, () => {
  const slugs = docsInEnglish();
  assert.equal(slugs.length, 12, `the English docs folder has ${slugs.length} pages; 12 were expected`);
  const missing = pagesOf(localeCodes).map(([, address]) => address).filter((address) => !existsSync(join(dist, address, 'index.html')));
  assert.deepEqual(missing, [], 'addresses without an index.html in dist/');
  // The other direction: a file in a language folder must translate an English page of the same name. Otherwise it
  // would build an address that no sidebar or search result ever points to.
  const orphans = [];
  for (const lang of localeCodes) {
    const folder = join(docsSource, lang);
    if (!existsSync(folder)) continue;
    for (const file of readdirSync(folder)) {
      const { name, ext } = parse(file);
      if (ext !== '.md' || !slugs.includes(name)) orphans.push(`${lang}/${file}`);
    }
  }
  assert.deepEqual(orphans, [], 'files under src/content/docs/<lang>/ that match no English page');
});

test('Turkish has every message and every docs page that English has', { skip }, () => {
  assert.ok(completeLanguages().includes('tr'), 'Turkish is incomplete; npm run check:i18n lists what is missing');
});

test('pages of a finished language: own lang, no banner or English, indexable, hreflang to every finished language', { skip }, () => {
  const finished = completeLanguages();
  const expected = [...finished.map(htmlLang), 'x-default'].sort();
  for (const [lang, address] of pagesOf(finished)) {
    const html = htmlAt(address);
    assert.match(html, new RegExp(`<html lang="${htmlLang(lang)}"`), `${address}: <html lang> is not ${htmlLang(lang)}`);
    assert.doesNotMatch(html, /class="english-note/, `${address}: shows the fallback banner`);
    assert.doesNotMatch(html, /<meta name="robots" content="noindex/, `${address}: carries robots noindex`);
    // the sample note in the hero is an English file like the other sample files, and may say so; nothing else may
    // product names keep their English capitals in a text set in capitals (src/data/caps.ts); they are names, not English text
    const named = html.replace(new RegExp(`<span lang="en" translate="no">(?:${productNames.join('|')})</span>`, 'g'), '');
    const english = [...named.matchAll(/<(?:span|article|div|p|td|th|h\d|li|b|dt|dd)\b[^>]*\slang="en"[^>]*>/g)].map(([tag]) => tag).filter((tag) => !tag.includes('class="pane md"'));
    if (lang !== defaultLocale) assert.deepEqual(english, [], `${address}: elements marked lang="en" remain`);
    assert.match(html, new RegExp(`<link rel="canonical" href="${siteAddress}${address}"`), `${address}: canonical link missing or wrong`);
    const offered = [...new Set(hreflangsOf(html))].sort();
    assert.deepEqual(offered, expected, `${address}: hreflang lists ${offered}, expected ${expected}`);
  }
});

test('an unfinished language falls back to English: marked lang="en", announced, noindex, absent from hreflang', { skip }, () => {
  const finished = completeLanguages();
  const allowed = new Set(['x-default', ...finished.map(htmlLang)]);
  const unfinished = localeCodes.filter((code) => !finished.includes(code));
  for (const [lang, address] of pagesOf(unfinished)) {
    const html = htmlAt(address);
    assert.match(html, new RegExp(`<html lang="${htmlLang(lang)}"`), `${address}: <html lang> is not ${htmlLang(lang)}`);
    assert.match(html, /class="english-note/, `${address}: no fallback banner (.english-note)`);
    assert.match(html, /<meta name="robots" content="noindex/, `${address}: lacks robots noindex`);
    assert.match(html, /<h1[^>]*>\s*<span lang="en">|<article class="reading-page" lang="en"/, `${address}: the fallback text carries no lang="en"`);
    // finished languages and x-default may be offered; this language and its unfinished peers may not
    const strays = hreflangsOf(html).filter((value) => !allowed.has(value));
    assert.deepEqual(strays, [], `${address}: hreflang points to an unfinished language`);
  }
});

test('each page names the product in <title> and has a description and the share image', { skip }, () => {
  for (const [, address] of pagesOf(localeCodes)) {
    const html = htmlAt(address);
    const title = between(html, '<title>', '</title>');
    assert.ok(title.includes(product.name), `${address}: <title> "${title}" does not contain ${product.name}`);
    assert.match(html, /<meta name="description" content="[^"]{20,}"/, `${address}: meta description missing or under 20 characters`);
    assert.match(html, new RegExp(`<meta property="og:image" content="${siteAddress}/img/og\\.png"`), `${address}: og:image is not ${product.site}/img/og.png`);
  }
});

test('built HTML and JSON have every {placeholder} filled', { skip }, () => {
  for (const file of builtFiles().filter((name) => /\.(html|json)$/.test(name))) {
    // data-nothing and data-listed keep {query} and {count} on purpose: the search script fills them in the browser
    const text = read(file).replace(/\sdata-(?:nothing|listed)="[^"]*"/g, '');
    assert.doesNotMatch(text, /\{(app|macos|tap|group|bundle|version|types|extensions|count|n|title|language)\}/, `${file}: an unfilled {placeholder}`);
  }
});

test('header, footer and homepage sections link to the docs in the page\'s own language', { skip }, () => {
  for (const lang of localeCodes) {
    const docsHome = docAddress(lang, 'index');
    const linksHome = (part) => part.includes(`href="${docsHome}"`);
    for (const address of [homeHref(lang), docAddress(lang, 'install'), docsHome, `${homeHref(lang)}features/code/`]) {
      const html = htmlAt(address);
      const header = between(html, '<header class="masthead"', '</header>');
      assert.ok(linksHome(header), `${address}: header has no link to ${docsHome}`);
      assert.ok(header.includes('class="strip-docs'), `${address}: header lacks the compact docs button (.strip-docs)`);
      assert.ok(linksHome(between(html, '<footer', '</footer>')), `${address}: footer has no link to ${docsHome}`);
    }
    const home = htmlAt(homeHref(lang));
    assert.ok(between(home, 'id="install"', '</section>').includes(`href="${docAddress(lang, 'install')}"`), `${homeHref(lang)}: #install has no link to the install page`);
    assert.ok(between(home, 'id="faq"', '</section>').includes(`href="${docAddress(lang, 'troubleshooting')}"`), `${homeHref(lang)}: #faq has no link to troubleshooting`);
  }
});

/** Opening tags of an HTML text. A quoted attribute value is stepped over whole, so a ">" inside it does not end the tag. */
const openingTags = (html) => html.match(/<[a-z][\w-]*(?:[^>"]|"[^"]*")*>/gi) ?? [];

/** For each built HTML file (its path inside dist/), the ids its elements declare, taken from the attributes of every
 *  opening tag. A file is read when a test first asks about it; later questions reuse the answer. */
const declaredIds = Object.create(null);
function idsDeclaredIn(file) {
  if (!(file in declaredIds)) {
    const ids = new Set();
    for (const tag of openingTags(read(file))) {
      const { id } = attributesOf(tag);
      if (id) ids.add(id);
    }
    declaredIds[file] = ids;
  }
  return declaredIds[file];
}

test('internal href and src targets, fragments included, resolve inside dist/', { skip }, () => {
  const wrong = [];
  let followed = 0;
  for (const file of htmlFiles()) {
    const here = new URL(`/${file.replace(/index\.html$/, '')}`, 'http://site');
    for (const [, raw] of read(file).matchAll(/\s(?:href|src)="([^"]+)"/g)) {
      const value = raw.replaceAll('&amp;', '&');
      if (/^(?:[a-z]+:|\/\/)/i.test(value)) continue; // absolute URLs and other schemes (mailto:, data:) are another test's concern
      if (!value.startsWith('/') && !value.startsWith('#')) { wrong.push(`${here.pathname}: "${value}" depends on where the page sits; site links begin with / or #`); continue; }
      const target = new URL(value, here);
      const path = decodeURIComponent(target.pathname);
      const targetFile = path.endsWith('/') ? `${path.slice(1)}index.html` : path.slice(1);
      followed++;
      if (!existsSync(join(dist, targetFile))) wrong.push(`${here.pathname} → ${value}: target file missing`);
      else if (target.hash && targetFile.endsWith('.html') && !idsDeclaredIn(targetFile).has(decodeURIComponent(target.hash.slice(1)))) wrong.push(`${here.pathname} → ${value}: no element with that id`);
    }
  }
  assert.deepEqual(wrong.slice(0, 20), [], `${wrong.length} unresolved links`);
  assert.ok(followed > 5000, `followed just ${followed} links; more than 5000 expected`);
});

/** Resources that elements of a page would load from a host other than the site's own, as "<tag> url". Plain links
 *  load nothing until followed and are not listed. */
const ownHost = new URL(product.site).host;
function foreignFetches(html) {
  const found = [];
  for (const [element, tag] of html.matchAll(/<(script|link|img|iframe|video|audio|source|embed|object|track)\b[^>]*>/g)) {
    for (const [, value] of element.matchAll(/\s(?:src|href|srcset|poster|data)="([^"]*)"/g)) {
      for (const url of value.split(',').map((part) => part.trim().split(/\s+/)[0])) {
        if (/^(?:https?:)?\/\//i.test(url) && new URL(url, product.site).host !== ownHost) found.push(`<${tag}> ${url}`);
      }
    }
  }
  return found;
}

/** Leftovers of Astro's built-in syntax highlighter, which the site does not use (its own CSS colours code): a <pre>
 *  with inline styles, or a class name starting with astro-code. */
function highlighterTraces(html) {
  const traces = [];
  for (const [opening] of html.matchAll(/<pre[^>]*>/g)) if (opening.includes('style=')) traces.push(opening);
  for (const [, names] of html.matchAll(/\sclass="([^"]*)"/g)) {
    if (names.split(/\s+/).some((name) => name.startsWith('astro-code'))) traces.push(`class="${names}"`);
  }
  return traces;
}

/** Whether an absolute address is one the site may link to: its own pages, the author's site, the app's repository
 *  (source, releases, trademark notes) and, once there is a film, the film's page on YouTube. */
const film = filmId();
const linkable = (href) => [product.site, product.authorSite, product.repo].some((base) => href === base || href.startsWith(`${base}/`))
  || (film !== null && href === watchHref(film));

test('external links go only to the site, the author, the repository or the film; nothing loads from elsewhere; no highlighter leftovers', { skip }, () => {
  for (const file of htmlFiles()) {
    const html = read(file);
    for (const [, raw] of html.matchAll(/\s(?:href|src|srcset|poster|action)="((?:https?:)?\/\/[^"]+)"/g)) {
      const href = raw.replaceAll('&amp;', '&');
      assert.ok(linkable(href), `${file}: external link ${href}`);
    }
    assert.deepEqual(foreignFetches(html), [], `${file}: loads resources from other hosts`);
    assert.deepEqual(highlighterTraces(html), [], `${file}: syntax colours come from Astro's highlighter, not the site's CSS`);
  }
});

test('the release: both download buttons lead to the latest release, no link offers a file, nothing is "coming"', { skip }, () => {
  assert.match(product.version, /^\d+\.\d+\.\d+$/, `product.version "${product.version}" is not a version like 1.0.0`);
  // the Latest release's page, never a file of one version: a versioned file would 404 as soon as the next release is
  // the latest, and before the first release
  assert.equal(downloadHref, `${product.repo}/releases/latest`);
  assert.equal(diskImage, `${product.name}-${product.version}.dmg`);
  // the release script names the disk image; when it sits beside the site the two have to agree
  const releaseScript = new URL('../../scripts/release/release.sh', import.meta.url);
  if (existsSync(releaseScript)) {
    assert.match(readFileSync(releaseScript, 'utf8'), new RegExp(`/${product.name}-\\$version\\.dmg"`), `scripts/release/release.sh no longer names the disk image ${product.name}-<version>.dmg`);
  }
  for (const lang of localeCodes) {
    const home = htmlAt(homeHref(lang));
    const downloads = [...home.matchAll(/<a\b[^>]*\sdata-download[^>]*>/g)].map(([tag]) => attributesOf(tag).href);
    assert.deepEqual(downloads, [downloadHref, downloadHref], `${homeHref(lang)}: expected the hero's and the install section's download buttons`);
    const install = between(home, 'id="install"', '</section>');
    assert.ok(install.includes(`<code>${diskImage}</code>`), `${homeHref(lang)}: #install does not name ${diskImage}`);
    assert.ok(install.includes(`href="${releasesHref}"`), `${homeHref(lang)}: #install does not link every release`);
    assert.doesNotMatch(install, /class="soon"/, `${homeHref(lang)}: #install still marks a way as coming`);
    for (const address of addressesOf(lang)) {
      const html = htmlAt(address);
      const files = [...html.matchAll(/href="([^"]*\.dmg)"/g)].map(([, href]) => href);
      assert.deepEqual(files, [], `${address}: links a disk image file instead of the latest release`);
      assert.doesNotMatch(html, /<a\b[^>]*\sdownload[\s=>]/, `${address}: an <a download> link`);
    }
  }
});

test('labels in capitals keep the product names in English capitals in Turkish ("QUICK LOOK", not "QUİCK LOOK")', { skip }, () => {
  const kickers = (lang) => [...htmlAt(homeHref(lang)).matchAll(/<p class="kicker"[^>]*>(.*?)<\/p>/g)].map(([, inner]) => inner);
  const tr = kickers('tr');
  assert.ok(tr.some((inner) => inner.includes('<span lang="en" translate="no">Quick Look</span>')), `tr kickers: ${tr.join(' | ')}`);
  for (const inner of tr) assert.doesNotMatch(inner.replace(/<span lang="en" translate="no">[^<]*<\/span>/g, ''), new RegExp(productNames.join('|')), `tr kicker with a bare product name: ${inner}`);
  for (const inner of kickers('en')) assert.doesNotMatch(inner, /<span lang="en">/, `en kicker: ${inner}`);
});

test('the update feed belongs to pages.yml: the build makes no appcast.xml and no page links to it as a file of the site', { skip }, () => {
  assert.equal(appcastHref, `${product.site}/appcast.xml`);
  assert.ok(!existsSync(join(dist, 'appcast.xml')), 'dist/appcast.xml exists: pages.yml refuses a build that brings its own feed');
  for (const file of htmlFiles()) assert.doesNotMatch(read(file), /\s(?:href|src)="(?:\/|https:\/\/dikiz\.halil\.works\/)appcast\.xml"/, `${file}: links /appcast.xml, which only the deployed site has`);
  const cname = readFileSync(new URL('../public/CNAME', import.meta.url), 'utf8');
  assert.equal(cname, `${new URL(product.site).host}\n`, 'public/CNAME must hold the site\'s host and nothing else');
  assert.equal(read('CNAME'), cname, 'dist/CNAME differs from public/CNAME');
});

test('the film: hidden while its id is empty; once set, one facade per homepage that asks nothing of YouTube before the click', { skip }, () => {
  for (const lang of localeCodes) {
    const home = htmlAt(homeHref(lang));
    const facades = [...home.matchAll(/<div\b[^>]*\sdata-player="[^"]*"[^>]*>/g)].map(([tag]) => attributesOf(tag));
    assert.doesNotMatch(home, /<iframe\b/, `${homeHref(lang)}: an <iframe> in the built page`);
    if (film === null) {
      assert.equal(facades.length, 0, `${homeHref(lang)}: a film facade although src/data/video.ts has no id`);
      assert.doesNotMatch(home, /data-film|youtube/i, `${homeHref(lang)}: mentions the film although it has no id`);
      continue;
    }
    assert.equal(facades.length, 1, `${homeHref(lang)}: expected one film facade`);
    assert.equal(facades[0]['data-player'].replaceAll('&amp;', '&'), playerSrc(film, htmlLang(lang)), `${homeHref(lang)}: the player address`);
    assert.equal(new URL(facades[0]['data-player'].replaceAll('&amp;', '&')).host, 'www.youtube-nocookie.com');
    assert.ok(home.includes(`href="${watchHref(film).replaceAll('&', '&amp;')}"`), `${homeHref(lang)}: the Play link does not lead to the film's page`);
  }
  for (const file of htmlFiles().filter((name) => !/^(?:[a-z-]+\/)?index\.html$/.test(name))) {
    assert.doesNotMatch(read(file), /data-player=/, `${file}: the film appears outside the homepages`);
  }
});

/** The JSON-LD blocks of a page, parsed. */
const structuredData = (html) => [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)].map(([, json]) => JSON.parse(json));

test('each homepage describes the app (Apache 2.0, free, this version) and the film in JSON-LD; other pages carry none', { skip }, () => {
  for (const lang of localeCodes) {
    const home = homeHref(lang);
    const blocks = structuredData(htmlAt(home));
    assert.equal(blocks.length, 1, `${home}: expected one JSON-LD block`);
    const graph = blocks[0]['@graph'];
    const app = graph.find((node) => node['@type'] === 'SoftwareApplication');
    assert.ok(app, `${home}: no SoftwareApplication`);
    assert.equal(app.name, product.name);
    assert.equal(app.license, licence.href, `${home}: the licence`);
    assert.equal(app.softwareVersion, product.version);
    assert.equal(app.downloadUrl, downloadHref);
    assert.equal(app.inLanguage, htmlLang(lang));
    assert.equal(app.offers.price, '0');
    assert.equal(app.url, new URL(home, product.site).href);
    const video = graph.find((node) => node['@type'] === 'VideoObject');
    if (film === null) {
      assert.equal(video, undefined, `${home}: a VideoObject although there is no film`);
      continue;
    }
    assert.ok(video, `${home}: no VideoObject`);
    assert.equal(video.name, filmFacts.title);
    assert.equal(video.uploadDate, filmFacts.uploaded);
    assert.equal(video.duration, filmFacts.duration);
    assert.equal(video.embedUrl, embedHref(film));
    assert.equal(new URL(video.embedUrl).host, 'www.youtube-nocookie.com');
    assert.deepEqual(video.thumbnailUrl, [filmFacts.poster, filmFacts.posterJpeg].map((path) => new URL(path, product.site).href));
    for (const path of [filmFacts.poster, filmFacts.posterJpeg]) assert.ok(existsSync(join(dist, path)), `dist${path} is missing`);
    assert.deepEqual(app.subjectOf, { '@id': video['@id'] });
  }
  for (const file of htmlFiles().filter((name) => !/^(?:[a-z-]+\/)?index\.html$/.test(name))) {
    assert.equal(structuredData(read(file)).length, 0, `${file}: JSON-LD outside the homepages`);
  }
});

test('the licence is Apache 2.0 everywhere: every footer, the homepage FAQ and the about page link LICENSE; no page says MIT', { skip }, () => {
  const licenceLink = `<a href="${licence.href}">${licence.name}</a>`;
  for (const lang of localeCodes) {
    for (const address of addressesOf(lang)) {
      const html = htmlAt(address);
      assert.ok(between(html, '<footer', '</footer>').includes(licenceLink), `${address}: the footer does not link the licence`);
      assert.doesNotMatch(html.replace(/<script[\s\S]*?<\/script>/g, ''), /\bMIT\b/, `${address}: mentions MIT`);
    }
    assert.ok(between(htmlAt(homeHref(lang)), 'id="faq"', '</section>').includes(licenceLink), `${homeHref(lang)}: the FAQ does not link the licence`);
    assert.ok(between(htmlAt(`${homeHref(lang)}about/`), 'id="ab-licence"', '</section>').includes(licenceLink), `${homeHref(lang)}about/: does not link the licence`);
    assert.ok(htmlAt(docAddress(lang, 'faq')).includes(`href="${licence.href}"`), `${docAddress(lang, 'faq')}: does not link the licence`);
  }
});

test('the brew command may break only after a space or a slash', { skip }, () => {
  const command = `brew install --cask ${product.tap}`;
  for (const lang of localeCodes) {
    const home = homeHref(lang);
    const shown = between(between(htmlAt(home), 'class="command"', '</div>'), '<code>', '</code>');
    const pieces = [...shown.matchAll(/<span>([^<]*)<\/span>/g)].map(([, piece]) => piece);
    assert.equal(pieces.join(''), command, `${home}: the pieces join to "${pieces.join('')}"`);
    assert.equal(shown.replace(/<span>[^<]*<\/span>/g, '').replaceAll('<wbr>', ''), '', `${home}: markup besides the <span> pieces and <wbr>`);
    assert.equal((shown.match(/<wbr>/g) ?? []).length, pieces.length - 1, `${home}: the number of <wbr> is not one less than the pieces`);
    // the break points: every piece but the last ends in a space or "/"
    for (const piece of pieces.slice(0, -1)) assert.match(piece, /[ /]$/, `${home}: piece "${piece}" would allow a break mid-word`);
    for (const part of product.tap.split('/')) assert.ok(pieces.some((piece) => piece.replace(/[ /]$/, '') === part), `${home}: tap segment "${part}" is split across pieces`);
  }
  for (const { rule } of allRules(siteCss()).filter(({ rule }) => rule.selectors?.some((selector) => selector.includes('.command')))) {
    const decls = new Map(rule.declarations);
    assert.notEqual(decls.get('word-break'), 'break-all', `${rule.selectors}: word-break: break-all`);
    assert.notEqual(decls.get('overflow-wrap'), 'anywhere', `${rule.selectors}: overflow-wrap: anywhere`);
  }
  assert.equal(declared(allRules(siteCss()).map(({ rule }) => rule), '.command code span').get('white-space'), 'nowrap', '.command code span lacks white-space: nowrap');
});

/** The two visitor settings that ask for opaque surfaces, with the media condition each one is written as. */
const opaqueSettings = [
  ['Reduce Transparency', '(prefers-reduced-transparency: reduce)'],
  ['Increase Contrast', '(prefers-contrast: more)'],
];

test('the header strip drops its blur and turns opaque under each opaque-surface setting', { skip }, () => {
  const css = siteCss();
  for (const [setting, query] of opaqueSettings) {
    const strip = declared(rulesUnder(css, query), '.strip');
    assert.equal(strip.get('backdrop-filter'), 'none', `${setting}: .strip still has a backdrop-filter`);
    assert.equal(strip.get('background'), 'var(--opaque)', `${setting}: .strip background is not var(--opaque)`);
  }
});

test('glass, cards and pills turn opaque under each opaque-surface setting, and no heavier rule repaints them', { skip }, () => {
  const css = siteCss();
  for (const [setting, query] of opaqueSettings) {
    const rules = rulesUnder(css, query);
    for (const selector of ['.chrome-glass', '.btn.chrome-glass']) {
      assert.equal(declared(rules, selector).get('backdrop-filter'), 'none', `${setting}: ${selector} still has a backdrop-filter`);
      assert.equal(declared(rules, selector).get('background'), 'var(--opaque)', `${setting}: ${selector} background is not var(--opaque)`);
    }
    for (const selector of ['.card', '.sheen-pill']) assert.equal(declared(rules, selector).get('background'), 'var(--surface)', `${setting}: ${selector} background is not var(--surface)`);
  }
  // A selector that names a surface class plus something more (a variant, :hover, a shade) outranks the bare class. Out
  // of the setting blocks such a rule may only change the surface's custom properties; if it set a background it would
  // win over the opaque fallbacks above. Hovers reached through another class (.fam:hover) are measured in the browser
  // by tests/layout.test.mjs.
  const settingBlock = /prefers-reduced-transparency|prefers-contrast|forced-colors/;
  const named = /\.(?:chrome-glass|card|sheen-pill)(?![\w-])/, bare = /^\.(?:chrome-glass|card|sheen-pill)$/;
  let weighed = 0;
  for (const file of cssFiles()) {
    for (const { rule, within } of allRules(parseCss(read(file)))) {
      if (!rule.selectors || within.some((at) => settingBlock.test(at))) continue;
      const heavier = rule.selectors.map((selector) => selector.replace(/:not\([^)]*\)/g, '')).filter((selector) => named.test(selector) && !bare.test(selector));
      if (!heavier.length) continue;
      weighed++;
      for (const [property] of rule.declarations) assert.ok(!/^background(?:-color|-image)?$/.test(property), `${heavier}: sets ${property} outside the setting blocks and would override the opaque fallback`);
    }
  }
  assert.ok(weighed > 0, 'found no variant or hover rule on a surface, so the loop above checked nothing');
});

test('without backdrop-filter support .chrome-glass falls back to the dense fill', { skip }, () => {
  const glass = declared(rulesUnder(siteCss(), '@supports', 'not', 'backdrop-filter'), '.chrome-glass');
  assert.match(glass.get('background') ?? '', /var\(--glass-dense\)/, '.chrome-glass has no var(--glass-dense) background under @supports not (backdrop-filter)');
});

test('in forced-colors mode glass and cards are outlined with a 1px solid border', { skip }, () => {
  const rules = rulesUnder(siteCss(), '(forced-colors:active)');
  for (const selector of ['.chrome-glass', '.card']) assert.match(declared(rules, selector).get('border') ?? '', /^1px solid/, `${selector}: no 1px solid border under forced-colors`);
});

test('a page carries at most 10 .chrome-glass elements', { skip }, () => {
  let most = 0;
  for (const file of htmlFiles()) {
    const surfaces = [...read(file).matchAll(/\sclass="[^"]*\bchrome-glass\b[^"]*"/g)].length;
    assert.ok(surfaces <= 10, `${file}: ${surfaces} glass surfaces, the limit is 10`);
    most = Math.max(most, surfaces);
  }
  assert.ok(most > 0, 'no .chrome-glass found on any page');
});

test('no keyframe or transition touches a filter, glass transitions name their properties, and the backlight stops', { skip }, () => {
  const glass = /\.(?:chrome-glass|strip|languages|files|shelf-panel|btn)(?![\w-])/;
  const timing = /^(?:[\d.]+m?s|ease(?:-in|-out|-in-out)?|linear|step-start|step-end|steps\(|cubic-bezier\(|var\()/;
  let backlights = 0;
  const keyframesWithFilter = (items, file) => {
    for (const item of items) {
      if (!item.at) continue;
      if (item.at.startsWith('@keyframes')) {
        for (const frame of item.inside) for (const [property] of frame.declarations ?? []) assert.ok(!property.includes('filter'), `${file}: ${item.at} has ${property} in a keyframe`);
      } else keyframesWithFilter(item.inside, file);
    }
  };
  for (const file of cssFiles()) {
    const tree = parseCss(read(file));
    keyframesWithFilter(tree, file);
    for (const { rule, within } of allRules(tree)) {
      if (!rule.selectors || within.some((at) => at.startsWith('@keyframes'))) continue;
      const selector = rule.selectors.join(', ');
      for (const [property, value] of rule.declarations) {
        if (property === 'transition' || property === 'transition-property') {
          assert.doesNotMatch(value, /filter/, `${file}: ${selector} transition mentions a filter (${value})`);
          // on glass each transition must name a property: "all", or a shorthand that starts with a time or an easing,
          // would animate backdrop-filter along with everything else
          if (glass.test(selector)) {
            for (const item of value.split(/,(?![^(]*\))/).map((one) => one.trim()).filter((one) => one !== 'none')) {
              const unnamed = item === 'all' || item.startsWith('all ') || (property === 'transition' && timing.test(item));
              assert.ok(!unnamed, `${file}: ${selector} "${property}: ${value}" leaves the property unnamed, so the blur would animate too`);
            }
          }
        }
        // the backlight behind the glass moves a bounded number of times, then the page can sit idle while it is read
        // (the minifier writes the pseudo-elements with a single colon)
        if (/\.backlit::?(?:before|after)/.test(selector) && (property === 'animation' || property === 'animation-iteration-count')) {
          backlights++;
          assert.doesNotMatch(value, /infinite/, `${file}: ${selector} repeats without end`);
        }
      }
    }
  }
  assert.ok(backlights > 0, 'found no backlight animation to check');
});

test('clicks fall through the header bar except on its popover', { skip }, () => {
  const rules = allRules(siteCss()).map(({ rule }) => rule);
  assert.equal(declared(rules, '.masthead').get('pointer-events'), 'none', '.masthead takes pointer events again; the popover guard below has become pointless');
  const header = between(htmlAt('/'), '<header class="masthead"', '</header>');
  const floating = [...header.matchAll(/<[a-z][\w-]*\s[^>]*>/g)]
    .map(([tag]) => ({ tag, attrs: attributesOf(tag) }))
    .filter(({ attrs }) => 'popover' in attrs);
  assert.notEqual(floating.length, 0, 'found no [popover] element inside .masthead');
  const catchesClicks = (name) => declared(rules, `.${name}`).get('pointer-events') === 'auto';
  for (const { tag, attrs } of floating) {
    const names = (attrs.class ?? '').split(' ').filter((name) => name !== '');
    assert.ok(names.some(catchesClicks), `${tag}: no class of it sets pointer-events: auto, so a click inside lands on the page and dismisses it`);
  }
});

test('every local <img> exists, has alt, width and height in its file\'s proportions, and raster files are never upscaled', { skip }, () => {
  for (const [, address] of pagesOf(localeCodes)) {
    for (const [tag] of htmlAt(address).matchAll(/<img\b[^>]*>/g)) {
      const { src, alt, width: drawnWidth, height: drawnHeight } = attributesOf(tag);
      if (!src?.startsWith('/')) continue;
      const file = join(dist, src);
      assert.ok(existsSync(file), `${address}: ${src} not found in dist/`);
      assert.notEqual(alt, undefined, `${address}: ${src} lacks an alt attribute`);
      const drawn = [Number(drawnWidth), Number(drawnHeight)];
      assert.ok(drawn[0] > 0 && drawn[1] > 0, `${address}: ${src} lacks width or height`);
      const [width, height] = pictureSize(file);
      assert.ok(Math.abs(width * drawn[1] - height * drawn[0]) < 0.01 * width * drawn[1], `${address}: ${src} file is ${width}×${height}, attributes say ${drawn.join('×')}`);
      // SVG scales freely; a raster file may only be shown at its size or smaller
      if (!src.endsWith('.svg')) assert.ok(width >= drawn[0], `${address}: ${src} upscaled from ${width} px to ${drawn[0]} px`);
    }
  }
});

/** A path under shots/ split into { folder, id, kind }: "tr/settings-general.webp" or "finder-thumbnails.placeholder.svg".
 *  null when the path does not follow that naming. */
function shotName(relative) {
  const parts = relative.split('/');
  if (parts.length > 2 || (parts.length === 2 && !/^[a-z-]+$/.test(parts[0]))) return null;
  const file = parts[parts.length - 1];
  const kind = ['.placeholder.svg', '.webp'].find((ending) => file.endsWith(ending));
  const id = kind && file.slice(0, -kind.length);
  return id && /^[a-z0-9-]+$/.test(id) ? { folder: parts.length === 2 ? parts[0] : '', id, kind } : null;
}

test('screenshots follow SHOTS.md: a placeholder each, files named by id, WebP within 200 KiB, drawn lazily at half size, and no placeholder on a page', { skip }, () => {
  // the ids are the first column of the table rows, written in backticks
  const rows = readFileSync(new URL('../SHOTS.md', import.meta.url), 'utf8').split('\n').filter((line) => line.startsWith('| `'));
  const ids = rows.map((line) => line.split('|')[1].trim()).filter((cell) => /^`[a-z0-9-]+`$/.test(cell)).map((cell) => cell.slice(1, -1));
  assert.ok(ids.length >= 12, `SHOTS.md has only ${ids.length} rows`);
  for (const id of ids) assert.ok(existsSync(join(dist, 'shots', `${id}.placeholder.svg`)), `${id}: shots/${id}.placeholder.svg was not built`);
  const strays = [], heavy = [];
  for (const file of builtFiles().filter((name) => name.startsWith('shots/'))) {
    const shot = shotName(file.slice('shots/'.length));
    if (!shot || !ids.includes(shot.id)) { strays.push(file); continue; }
    const bytes = statSync(join(dist, file)).size;
    if (shot.kind === '.webp' && bytes > 200 * 1024) heavy.push(`${file}: ${(bytes / 1024).toFixed(1)} KiB`);
  }
  assert.deepEqual(strays, [], 'files in dist/shots/ that are not <id>.webp or <id>.placeholder.svg for an id in SHOTS.md');
  assert.deepEqual(heavy, [], 'screenshots above the 200 KiB budget');
  for (const [lang, address] of pagesOf(localeCodes)) {
    for (const [tag] of htmlAt(address).matchAll(/<img\b[^>]*\/shots\/[^>]*>/g)) {
      const shown = attributesOf(tag), { src } = shown, id = shotName(src.replace(/^\/shots\//, ''))?.id;
      assert.ok(ids.includes(id), `${address}: ${src} has no row in SHOTS.md`);
      // a placeholder says "screenshot placeholder · see SHOTS.md": a note for the site's authors, never for its readers
      assert.ok(!src.endsWith('.placeholder.svg'), `${address}: shows the placeholder ${src}; take the picture (SHOTS.md) or leave it out of the page`);
      assert.equal(shown.loading, 'lazy', `${address}: ${src} lacks loading="lazy"`);
      const [width, height] = pictureSize(join(dist, src));
      assert.deepEqual([Number(shown.width), Number(shown.height)], [Math.round(width / 2), Math.round(height / 2)], `${address}: ${src} should be drawn at half of ${width}×${height}`);
      if (src.startsWith(`/shots/${lang}/`)) continue;
      assert.ok(!existsSync(join(dist, 'shots', lang, `${id}.webp`)), `${address}: uses ${src} although shots/${lang}/${id}.webp exists`);
    }
  }
});

test('og.png measures 1200×630 and icon-180.png 180×180', { skip }, () => {
  assert.deepEqual(pictureSize(join(dist, 'img', 'og.png')), [1200, 630], 'og.png has the wrong size');
  assert.deepEqual(pictureSize(join(dist, 'img', 'icon-180.png')), [180, 180], 'icon-180.png has the wrong size');
});

// ---- File types: src/data/types.json against the tables and the counts --------------------------------------------

const types = JSON.parse(readFileSync(new URL('../src/data/types.json', import.meta.url), 'utf8'));
const typeRows = (html) => [...html.matchAll(/<tr id="type-([^"]+)"/g)].map(([, id]) => id);

test('types.json: unique ids, a known family, extensions or names, and an English name for each', () => {
  const english = messageFile(defaultLocale);
  assert.ok(types.length >= 100, `types.json has ${types.length} entries; at least 100 expected`);
  assert.equal(new Set(types.map((type) => type.id)).size, types.length, 'types.json repeats an id');
  for (const type of types) {
    assert.ok(families.includes(type.family), `${type.id}: unknown family "${type.family}"`);
    assert.ok(english.types.names[type.id], `${type.id}: en.json types.names has no entry`);
    assert.ok(type.later === undefined || type.later === true, `${type.id}: later is "${type.later}"`);
    assert.ok(type.extensions.length + (type.names ?? []).length, `${type.id}: no extension and no file name`);
    for (const token of type.extensions.filter((e) => e.startsWith('@'))) assert.ok(english.types.tokens[token.slice(1)], `${type.id}: en.json types.tokens has no ${token}`);
  }
  for (const family of families) assert.ok(types.some((type) => type.family === family), `family ${family} has no types`);
  for (const id of Object.keys(english.types.names)) assert.ok(types.some((type) => type.id === id), `en.json types.names.${id} matches no type`);
});

test('type tables: the docs page has every type exactly once, each feature page exactly its family', { skip }, () => {
  const sorted = (list) => [...list].sort();
  for (const lang of localeCodes) {
    const all = docAddress(lang, 'file-types');
    assert.deepEqual(sorted(typeRows(htmlAt(all))), sorted(types.map((type) => type.id)), `${all}: table rows differ from types.json`);
    for (const family of families) {
      const address = `${homeHref(lang)}features/${family}/`;
      assert.deepEqual(sorted(typeRows(htmlAt(address))), sorted(types.filter((type) => type.family === family).map((type) => type.id)), `${address}: table rows differ from the ${family} types`);
    }
  }
});

test('the numbers on the homepage agree with types.json, counting only the types the released version shows', { skip }, () => {
  // The homepage promises what the download does: types of the "Later" wave are in the tables but not in the numbers.
  const shipped = types.filter(released);
  assert.ok(shipped.length > 0 && shipped.length < types.length, 'types.json should hold both released and later types');
  const extensions = new Set(shipped.flatMap((type) => type.extensions).filter((entry) => !entry.startsWith('@'))).size;
  assert.ok(htmlAt('/').includes(`${shipped.length} kinds of file and ${extensions} extensions`), `English homepage: expected ${shipped.length} kinds and ${extensions} extensions`);
  assert.ok(htmlAt('/tr/').includes(`${shipped.length} çeşit dosya ve ${extensions} uzantı`), `Turkish homepage: expected ${shipped.length} kinds and ${extensions} extensions`);
  for (const family of families) {
    const kinds = shipped.filter((type) => type.family === family).length;
    assert.ok(htmlAt('/').includes(`${kinds} kinds of file`), `${family} card: expected ${kinds} kinds of file`);
  }
});

// ---- Docs: search indexes, the sidebar, and the real names of places and commands ----------------------------------

/** What is wrong with one entry of a search index, as short sentences; an empty list means nothing is. `ids` holds the
 *  ids declared on the page the entry describes. */
function searchEntryFaults(entry, ids) {
  const faults = [];
  for (const field of ['title', 'text']) {
    if (typeof entry[field] !== 'string' || entry[field].trim() === '') faults.push(`"${field}" is blank`);
  }
  for (const field of ['section', 'summary', 'further']) {
    if (typeof entry[field] !== 'string') faults.push(`"${field}" is not a string`);
  }
  for (const field of ['title', 'text', 'summary', 'further']) {
    if (openingTags(String(entry[field] ?? '')).length > 0 || /<\/[a-z]/i.test(String(entry[field] ?? ''))) faults.push(`"${field}" carries HTML tags`);
  }
  if (!Array.isArray(entry.headings)) faults.push('"headings" is not a list');
  else {
    for (const { id, text } of entry.headings) {
      if (typeof text !== 'string' || text === '') faults.push(`heading #${id} has no words`);
      if (!ids.has(id)) faults.push(`heading #${id} is not an id on the page`);
    }
  }
  return faults;
}

test('each language serves its own search index: named by the box, one sound entry per docs page, below 200 KiB', { skip }, () => {
  const slugs = docsInEnglish();
  const faults = [];
  for (const lang of localeCodes) {
    const docsHome = docAddress(lang, 'index');
    const indexAddress = `${docsHome}search.json`;
    const named = attributesOf(between(htmlAt(docsHome), '<div class="lookup"', '>'))['data-search-file'];
    if (named !== indexAddress) faults.push(`${docsHome}: the search box names ${named ?? 'no file'}, not ${indexAddress}`);

    const file = join(dist, indexAddress);
    if (!existsSync(file)) {
      faults.push(`${indexAddress}: no such file in dist/`);
      continue;
    }
    const kib = statSync(file).size / 1024;
    if (kib >= 200) faults.push(`${indexAddress}: ${kib.toFixed(1)} KiB, where 200 KiB is the ceiling`);

    const entries = JSON.parse(readFileSync(file, 'utf8'));
    const pages = new Set(slugs.map((slug) => docAddress(lang, slug)));
    const seen = new Map();
    for (const entry of entries) seen.set(entry.href, (seen.get(entry.href) ?? 0) + 1);
    for (const page of pages) if (seen.get(page) !== 1) faults.push(`${indexAddress}: ${page} appears ${seen.get(page) ?? 0} times`);
    for (const href of seen.keys()) if (!pages.has(href)) faults.push(`${indexAddress}: ${href} is no docs page of this language`);

    for (const entry of entries) {
      const pageFile = `${String(entry.href).slice(1)}index.html`;
      const ids = pages.has(entry.href) && existsSync(join(dist, pageFile)) ? idsDeclaredIn(pageFile) : new Set();
      for (const fault of searchEntryFaults(entry, ids)) faults.push(`${indexAddress}, ${entry.href}: ${fault}`);
    }
  }
  assert.deepEqual(faults, [], `${faults.length} faults across the search indexes`);
  // folding to bare letters happens while searching; the stored text keeps the language's own letters for quoting
  const turkish = readFileSync(join(dist, docAddress('tr', 'index'), 'search.json'), 'utf8');
  assert.ok(turkish.includes('Çöp Sepeti'), 'the Turkish index no longer contains "Çöp Sepeti" with its own letters');
});

test('the docs sidebar links each page once and marks only the open page as current', { skip }, () => {
  const slugs = docsInEnglish();
  for (const lang of [defaultLocale, 'tr', 'ja']) {
    for (const slug of slugs) {
      const address = docAddress(lang, slug);
      const links = [...between(htmlAt(address), 'id="docs-contents"', '</nav>').matchAll(/<a\b[^>]*>/g)].map(([tag]) => tag);
      assert.deepEqual(links.map((tag) => attributesOf(tag).href).sort(), slugs.map((other) => docAddress(lang, other)).sort(), `${address}: sidebar links differ from the docs pages`);
      const current = links.filter((tag) => attributesOf(tag)['aria-current'] === 'page');
      assert.equal(current.length, 1, `${address}: ${current.length} links carry aria-current="page"`);
      assert.equal(attributesOf(current[0]).href, address, `${address}: aria-current sits on ${attributesOf(current[0]).href}`);
    }
  }
});

test('the docs quote the real System Settings labels, qlmanage and pluginkit commands and the group container', { skip }, () => {
  const en = htmlAt(docAddress('en', 'enable-extensions')), tr = htmlAt(docAddress('tr', 'enable-extensions'));
  for (const words of ['General', 'Login Items &amp; Extensions', 'Quick Look']) assert.ok(en.includes(words), `en enable-extensions: "${words}" not found`);
  for (const words of ['Genel', 'Giriş Öğeleri ve Uzantılar', 'Quick Look']) assert.ok(tr.includes(words), `tr enable-extensions: "${words}" not found`);
  for (const lang of ['en', 'tr']) {
    const trouble = htmlAt(docAddress(lang, 'troubleshooting'));
    for (const command of ['qlmanage -r', 'qlmanage -r cache', 'qlmanage -p', `pluginkit -m -p com.apple.quicklook.preview | grep ${product.bundle}`]) assert.ok(trouble.includes(command), `${lang} troubleshooting: "${command}" not found`);
    assert.ok(htmlAt(docAddress(lang, 'uninstall')).includes(`~/Library/Group Containers/${product.group}`), `${lang} uninstall: group container path not found`);
  }
  // Apple's 3D preview comes back with the election's default, as the app's switch, the README and the cask's zap do it
  for (const lang of localeCodes) {
    const uninstall = htmlAt(docAddress(lang, 'uninstall'));
    assert.ok(uninstall.includes('pluginkit -e default -i com.apple.HydraQLPreviewExtension'), `${lang} uninstall: the pluginkit line that gives Apple's 3D preview back is not "-e default"`);
  }
});
