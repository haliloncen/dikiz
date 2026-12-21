// Turns the HTML that Astro renders from a docs Markdown file into the article markup the page shows. This runs when the
// page is built rather than when the Markdown is loaded, because Astro caches the loaded content across builds and a
// screenshot added to public/shots/ would otherwise go unnoticed. The Markdown features writers may use are listed in
// README, "Documentation"; below is one rule per element type.
import { type GuidePage } from './docs';
import { escapeHtml, make, parseHtml, type Element, type Node } from './html';
import { icon } from './icons';
import { shotFile } from './shots';
import { typesTable } from './types';
import { fillProduct } from '../config.mjs';
import { defaultLocale, homeHref, localeOf } from '../i18n/locales.mjs';
import type { Wording } from '../i18n/t';

/** The page being rendered, and the wording its labels and buttons use. */
interface Reading { page: GuidePage; wording: Wording }
type Rule = (element: Element, reading: Reading) => Node[];

const isElement = (node: Node | undefined, tag?: string): node is Element => typeof node === 'object' && (!tag || node.tag === tag);
const isBlank = (node: Node) => typeof node === 'string' && node.trim() === '';

/** Wraps one of the site's UI texts in an element. When that text's language differs from the article around it (a
 *  Turkish "Not" label above an English fallback paragraph), the element gets its own lang. */
function label({ page, wording }: Reading, tag: string, attrs: Record<string, string>, path: string): Element {
  const spoken = wording.borrowed(path) ? defaultLocale : page.lang;
  const lang = spoken === page.bodyLang ? undefined : localeOf(spoken).tag;
  return make(tag, { ...attrs, lang }, escapeHtml(wording.phrase(path)));
}

/* Keyboard shortcuts. Adjacent <kbd> elements (⌘ Y, or ⌘ + Y) form one chord that must not wrap in the middle, and the
   chord also stays attached to an opening bracket before it and to closing punctuation after it. The patterns include
   the full-width brackets and marks used in Chinese, Japanese and Korean. */
const opensBefore = /[([{（［「『【“‘]$/u;
const closesAfter = /^[)\]}）］」』】”’.,;:!?。、，．；：！？…]+/u;

function holdKeysTogether(nodes: Node[]): Node[] {
  const held: Node[] = [];
  const waiting = [...nodes];
  while (waiting.length) {
    const node = waiting.shift()!;
    if (!isElement(node, 'kbd')) { held.push(node); continue; }
    const chord: Node[] = [node];
    for (;;) {
      const joined = typeof waiting[0] === 'string' && waiting[0].trim() === '+' ? 1 : 0;
      if (!isElement(waiting[joined], 'kbd')) break;
      chord.push(...waiting.splice(0, joined + 1));
    }
    const before = held.at(-1), after = waiting[0];
    if (typeof before === 'string' && opensBefore.test(before)) {
      held[held.length - 1] = before.slice(0, -1);
      chord.unshift(before.slice(-1));
    }
    const closing = typeof after === 'string' ? after.match(closesAfter)?.[0] : undefined;
    if (closing) {
      waiting[0] = (after as string).slice(closing.length);
      chord.push(closing);
    }
    held.push(chord.length > 1 ? make('span', { class: 'chord' }, ...chord) : node);
  }
  return held;
}

/** "General › Login Items": a no-break space keeps each arrow on the line of the word before it. */
const keepArrows = (text: string) => text.replace(/ (?=[›→])/g, '\u00a0');

/** Docs links are written with English addresses; rewrite page addresses into the reader's language. File links stay. */
function localAddress(href: string, lang: string): string {
  const path = href.split('#')[0];
  return href.startsWith('/') && (path.endsWith('/') || !path) ? homeHref(lang) + href.slice(1) : href;
}

/** An image in a docs page must be a SHOTS.md screenshot; the version for the article's language wins when it exists. */
function screenshot({ attrs }: Element, { page }: Reading): Element {
  const id = attrs.src?.match(/^\/shots\/([\w-]+)\.webp$/)?.[1];
  if (!id) throw new Error(`docs ${page.bodyLang}/${page.slug}: "${attrs.src}" is not /shots/<id>.webp, with an id from SHOTS.md`);
  const file = shotFile(id, page.bodyLang);
  return make('img', {
    src: file.src, alt: attrs.alt ?? '', width: `${file.width}`, height: `${file.height}`,
    loading: 'lazy', decoding: 'async', 'data-shot': id,
  });
}

const notices = { note: 'guide.note', tip: 'guide.tip', warning: 'guide.warning' };

const rules: Record<string, Rule> = {
  // a blockquote opening with [!NOTE], [!TIP] or [!WARNING] becomes a callout with a translated label
  blockquote(quote, reading) {
    const [kind] = Object.keys(notices).filter((name) => {
      const first = quote.inside.find((node) => isElement(node)) as Element | undefined;
      return first?.tag === 'p' && typeof first.inside[0] === 'string' && first.inside[0].trimStart().startsWith(`[!${name.toUpperCase()}]`);
    }) as (keyof typeof notices)[];
    const text = quote.inside.flatMap((node) => shape(node, reading));
    if (!kind) return [{ ...quote, inside: text }];
    const opening = text.find((node) => isElement(node)) as Element;
    opening.inside[0] = (opening.inside[0] as string).replace(/^\s*\[!\w+\]\s*/, '');
    // drop the first paragraph if the marker was all it held
    const rest = text.filter((node) => node !== opening || !opening.inside.every(isBlank));
    return [make('div', { class: `notice ${kind}`, role: 'note' }, label(reading, 'p', { class: 'notice-name' }, notices[kind]), ...rest)];
  },

  // a paragraph holding only images becomes a figure; the first image title becomes the caption
  p(paragraph, reading) {
    const pictures = paragraph.inside.filter((node) => !isBlank(node));
    if (!pictures.length || !pictures.every((node) => isElement(node, 'img'))) return [{ ...paragraph, inside: shapeAll(paragraph, reading) }];
    const caption = (pictures as Element[]).find((picture) => picture.attrs.title)?.attrs.title;
    return [make('figure', { class: 'shot' }, ...(pictures as Element[]).map((picture) => screenshot(picture, reading)), ...(caption ? [make('figcaption', {}, caption)] : []))];
  },
  img: (picture, reading) => [screenshot(picture, reading)],

  // code blocks keep their markup, are wrapped in a scrolling box (focusable, so arrow keys scroll it) and get a copy button
  pre: (code, reading) => [make('div', { class: 'codebox' },
    make('pre', { ...code.attrs, tabindex: '0' }, ...code.inside),
    make('button', { type: 'button', class: 'codebox-copy', 'data-clip': '', 'aria-label': escapeHtml(reading.wording.phrase('guide.copyCode')) },
      icon('copy', 15),
      label(reading, 'span', { 'data-when': 'before' }, 'guide.copy'),
      label(reading, 'span', { 'data-when': 'after', hidden: '' }, 'guide.copied')))],
  code: (code) => [code],

  // tables get a wrapper that scrolls sideways on its own
  table: (table, reading) => [make('div', { class: 'scroller' }, { ...table, inside: shapeAll(table, reading) })],

  // h2 and h3 get a trailing # link to themselves, for pointer users only (hidden from the tab order and screen readers)
  h2: heading,
  h3: heading,

  a: (link, reading) => [{ ...link, attrs: { ...link.attrs, href: localAddress(link.attrs.href ?? '', reading.page.lang) }, inside: shapeAll(link, reading) }],

  // <div data-types="code"></div> expands into that family's file-type table in the reader's language
  div: (box, reading) => ('data-types' in box.attrs ? parseHtml(typesTable(box.attrs['data-types'], reading.wording)) : [{ ...box, inside: shapeAll(box, reading) }]),
};

function heading(title: Element, reading: Reading): Node[] {
  const self = make('a', { class: 'heading-hash', href: `#${title.attrs.id}`, 'aria-hidden': 'true', tabindex: '-1' }, '#');
  return [{ ...title, inside: [...shapeAll(title, reading), ...(title.attrs.id ? [self] : [])] }];
}

function shape(node: Node, reading: Reading): Node[] {
  if (typeof node === 'string') return [keepArrows(node)];
  return rules[node.tag]?.(node, reading) ?? [{ ...node, inside: shapeAll(node, reading) }];
}

const shapeAll = (element: Element, reading: Reading) => holdKeysTogether(element.inside.flatMap((node) => shape(node, reading)));

/** The article of a docs page as a node tree, ready for printHtml() on the page or wordsOf() for the search index. */
export function docsText(page: GuidePage, wording: Wording): Node[] {
  const reading = { page, wording };
  return parseHtml(fillProduct(page.source)).flatMap((node) => shape(node, reading));
}
