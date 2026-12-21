// Helpers for tests/static.test.mjs that look at dist/ alone: the file list, the HTML of a page, a small CSS parser and
// picture dimensions. Apart from the list of locales they take nothing from src/, so a bug in the site cannot be
// repeated, and hidden, by the code that is meant to catch it.
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { defaultLocale, homeHref } from '../src/i18n/locales.mjs';

export const dist = new URL('../dist/', import.meta.url).pathname;
export const built = existsSync(join(dist, 'index.html'));

/** Paths of all regular files in dist/, relative to dist/. */
export const builtFiles = () => readdirSync(dist, { recursive: true, withFileTypes: true }).filter((entry) => entry.isFile())
  .map((entry) => join(entry.parentPath, entry.name).slice(dist.length));

/** HTML of a built page, given its address (/tr/docs/) or a file name that ends in .html (/404.html). */
export const htmlAt = (address) => readFileSync(join(dist, address.endsWith('.html') ? address : `${address}index.html`), 'utf8');

/** URL path of a docs page in a language, e.g. /tr/docs/settings/; the slug "index" is the docs home, /tr/docs/. */
export const docAddress = (lang, slug) => `${homeHref(lang)}docs/${slug === 'index' ? '' : `${slug}/`}`;
export { defaultLocale };

/** Text after the first `open` up to the next `close` (or to the end when no `close` follows); '' without `open`. */
export function between(html, open, close) {
  const start = html.indexOf(open);
  if (start === -1) return '';
  const end = html.indexOf(close, start + open.length);
  return html.slice(start + open.length, end === -1 ? undefined : end);
}

/** Attributes of one opening tag as a record without a prototype, names lower-cased. Astro always uses double quotes;
 *  a valueless attribute such as `popover` maps to ''. */
export function attributesOf(tag) {
  const found = Object.create(null);
  for (const [, name, value = ''] of tag.matchAll(/\s([a-zA-Z_:][\w:.-]*)(?:="([^"]*)")?/g)) found[name.toLowerCase()] = value;
  return found;
}

// ---- CSS ---------------------------------------------------------------------------------------------------------

/**
 * Parses CSS text into nested items. A block at-rule becomes { at: '@media (…)', inside: [...] }; a style rule becomes
 * { selectors: ['.a', '.b:hover'], declarations: [['color', 'red'], …] }. Comments go first; quoted strings and
 * bracketed groups are stepped over whole, so a ";" inside url(data:…) or a string never ends a declaration.
 */
export function parseCss(source) {
  let at = 0;
  const text = source.replace(/\/\*[^]*?\*\//g, '');
  // consume characters until one of `stops` turns up at bracket depth 0; strings are copied in one piece
  const upTo = (stops) => {
    let out = '', depth = 0;
    while (at < text.length) {
      const sign = text[at];
      if (sign === '"' || sign === "'") {
        const end = text.indexOf(sign, at + 1);
        out += text.slice(at, end + 1);
        at = end + 1;
        continue;
      }
      if (sign === '(' || sign === '[') depth++;
      if (sign === ')' || sign === ']') depth--;
      if (!depth && stops.includes(sign)) return out;
      out += sign;
      at++;
    }
    return out;
  };
  // the inside of a style rule: [property, value] pairs until the closing brace
  const declarations = () => {
    const pairs = [];
    for (;;) {
      const one = upTo(';}').trim();
      const colon = one.indexOf(':');
      if (colon > 0) pairs.push([one.slice(0, colon).trim().toLowerCase(), one.slice(colon + 1).trim()]);
      if (text[at] !== ';') return pairs;
      at++;
    }
  };
  const blockItems = () => {
    const items = [];
    while (at < text.length) {
      const prelude = upTo('{};').trim();
      const sign = text[at++];
      if (sign === '}' || sign === undefined) return items;
      if (sign === ';') continue; // a statement at-rule (@import, @charset) has no block to read
      if (prelude.startsWith('@') && !/^@(?:font-face|page|property)\b/.test(prelude)) items.push({ at: prelude, inside: blockItems() });
      else {
        items.push({ selectors: prelude.split(/,(?![^(]*\))/).map((one) => one.trim()), declarations: declarations() });
        at++;
      }
    }
    return items;
  };
  return blockItems();
}

const squeeze = (text) => text.replace(/\s+/g, '');

/** Every style rule of a parsed tree as { rule, within }, `within` being the preludes of the at-rules around it,
 *  outermost first. */
export function allRules(tree, within = []) {
  return tree.flatMap((item) => (item.at ? allRules(item.inside, [...within, item.at]) : [{ rule: item, within }]));
}

/** Style rules nested in at least one at-rule whose prelude contains each of `words` (whitespace is ignored). */
export const rulesUnder = (tree, ...words) =>
  allRules(tree).filter(({ within }) => within.some((at) => words.every((word) => squeeze(at).includes(squeeze(word))))).map(({ rule }) => rule);

/** The declarations of every rule whose selector list holds exactly `selector`, merged into a Map in source order, so a
 *  later rule overrides an earlier one as it would at equal specificity. */
export const declared = (rules, selector) =>
  new Map(rules.filter((rule) => rule.selectors?.includes(selector)).flatMap((rule) => rule.declarations));


/** The style sheets linked from the built homepage, joined in link order and parsed as one tree. Every page links the
 *  same sheets. */
export function siteCss() {
  const sheets = [];
  for (const [tag] of htmlAt('/').matchAll(/<link\b[^>]*>/g)) {
    const { rel, href } = attributesOf(tag);
    if (rel === 'stylesheet') sheets.push(readFileSync(join(dist, href), 'utf8'));
  }
  return parseCss(sheets.join('\n'));
}

// ---- Pictures ----------------------------------------------------------------------------------------------------

/** [width, height] of a PNG, a WebP (VP8, VP8L or VP8X) or an SVG (taken from its viewBox), read from the file. */
export function pictureSize(file) {
  const bytes = readFileSync(file);
  const name = (at) => bytes.toString('latin1', at, at + 4);
  if (bytes.toString('latin1', 1, 4) === 'PNG') return [bytes.readUInt32BE(16), bytes.readUInt32BE(20)];
  if (name(0) === 'RIFF' && name(8) === 'WEBP') {
    // RIFF chunks: a four-letter tag, a 32-bit little-endian size, the payload, and one pad byte after an odd size
    for (let at = 12; at + 8 <= bytes.length; at += 8 + bytes.readUInt32LE(at + 4) + (bytes.readUInt32LE(at + 4) & 1)) {
      const data = at + 8;
      if (name(at) === 'VP8X') return [(bytes.readUIntLE(data + 4, 3)) + 1, (bytes.readUIntLE(data + 7, 3)) + 1];
      if (name(at) === 'VP8L') {
        const bits = bytes.readUInt32LE(data + 1);
        return [(bits & 0x3fff) + 1, ((bits >>> 14) & 0x3fff) + 1];
      }
      if (name(at) === 'VP8 ') return [bytes.readUInt16LE(data + 6) & 0x3fff, bytes.readUInt16LE(data + 8) & 0x3fff];
    }
  }
  const box = bytes.toString('utf8').match(/viewBox="\s*[-\d.]+[\s,]+[-\d.]+[\s,]+([\d.]+)[\s,]+([\d.]+)\s*"/);
  if (box) return [Number(box[1]), Number(box[2])];
  throw new Error(`${file}: not a PNG, WebP or SVG with a viewBox`);
}
