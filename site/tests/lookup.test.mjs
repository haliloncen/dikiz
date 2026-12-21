// Unit checks of the DOM-free half of the docs search (src/scripts/lookup-core.ts), loaded straight from TypeScript by
// Node's type stripping: folding with its offset map, highlight ranges in scripts where folding changes the length,
// query words, points and order of pages, and the quote window. Needs no build.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { QUOTE, RESULT_LIMIT, addressWords, foldMap, piecesOf, quoteWindow, rangesOf, rank, score, termsOf } from '../src/scripts/lookup-core.ts';
import { bareLetters } from '../src/data/letters.ts';

const src = new URL('../src/', import.meta.url).pathname;

/** Source text that a highlight range covers, for readable assertions. */
const covered = (text, query) => rangesOf(foldMap(text), termsOf(query)).map(([from, to]) => text.slice(from, to));

test('folding one character at a time gives what bareLetters() gives, over every docs page and message file', () => {
  const texts = [];
  const docs = join(src, 'content/docs');
  for (const lang of readdirSync(docs)) {
    for (const file of readdirSync(join(docs, lang))) texts.push([`docs/${lang}/${file}`, readFileSync(join(docs, lang, file), 'utf8')]);
  }
  const messages = join(src, 'i18n/messages');
  for (const file of readdirSync(messages)) texts.push([`messages/${file}`, readFileSync(join(messages, file), 'utf8')]);
  assert.ok(texts.length > 200, `only ${texts.length} source files were read`);

  const disagreeing = [];
  for (const [name, text] of texts) {
    const map = foldMap(text);
    if (map.folded !== bareLetters(text)) disagreeing.push(`${name}: folded text differs`);
    if (map.begin.length !== map.folded.length || map.end.length !== map.folded.length) disagreeing.push(`${name}: offset lists do not match the folded length`);
    for (let unit = 0; unit < map.begin.length; unit++) {
      const backwards = unit > 0 && (map.begin[unit] < map.begin[unit - 1] || map.end[unit] < map.end[unit - 1]);
      if (backwards || map.end[unit] <= map.begin[unit] || map.end[unit] > text.length) {
        disagreeing.push(`${name}: offsets out of order at folded unit ${unit}`);
        break;
      }
    }
  }
  assert.deepEqual(disagreeing, []);
});

test('folding drops case, accents, vowel signs and width, and maps each folded unit to its source character', () => {
  assert.equal(foldMap('Düğme İçin ＳＶＧ').folded, 'dugme icin svg');
  assert.equal(foldMap('ılık').folded, 'ilik');
  const hangul = foldMap('한국');
  assert.equal(hangul.folded.length, 6, 'two syllables fold to six jamo');
  assert.deepEqual(hangul.begin, [0, 0, 0, 1, 1, 1]);
  assert.deepEqual(hangul.end, [1, 1, 1, 2, 2, 2]);
  const devanagari = foldMap('कि');
  assert.equal(devanagari.folded, 'क', 'the vowel sign folds away');
  assert.deepEqual([devanagari.begin, devanagari.end, devanagari.sourceLength], [[0], [1], 2]);
});

test('highlights cover whole clusters where folding changes the length: Hindi, Korean, decomposed accents, surrogates', () => {
  // the vowel signs and the nukta after a matched consonant belong to the highlight
  assert.deepEqual(covered('किताबें पढ़ें', 'पढ़ें'), ['पढ़ें']);
  assert.deepEqual(covered('किताबें पढ़ें', 'किताब'), ['किताबें']);
  // a query ending inside a syllable still marks that syllable
  assert.deepEqual(covered('한국어 문서', '국어'), ['국어']);
  assert.deepEqual(covered('한국어 문서', '하'), ['한']);
  // an accent typed as its own character stays with its letter
  assert.deepEqual(covered('Cafe\u0301 au lait', 'cafe'), ['Cafe\u0301']);
  assert.deepEqual(covered('Düğme ve DÜĞME', 'dugme'), ['Düğme', 'DÜĞME']);
  // full-width letters fold to plain ones; a character outside the Basic Multilingual Plane keeps both of its units
  assert.deepEqual(covered('abc and ＡＢＣ', 'abc'), ['abc', 'ＡＢＣ']);
  assert.deepEqual(covered('ok 😀 ok', '😀'), ['😀']);
});

test('highlight ranges are sorted and merged where words overlap or touch', () => {
  assert.deepEqual(rangesOf(foldMap('the theme'), termsOf('the theme')), [[0, 3], [4, 9]]);
  assert.deepEqual(rangesOf(foldMap('thethe'), termsOf('the')), [[0, 6]]);
  assert.deepEqual(rangesOf(foldMap('nothing here'), termsOf('svg')), []);
});

test('query words are folded, repeated ones dropped, longest first; a blank query has none', () => {
  assert.deepEqual(termsOf('  Ön   izleme ÖN '), ['izleme', 'on']);
  assert.deepEqual(termsOf(' \t '), []);
  assert.equal(addressWords('/tr/docs/enable-extensions/'), 'enable extensions');
  assert.equal(addressWords('/docs/'), '');
});

/** A page in search form, its fields folded the way the box folds them, with nothing in it but what a test sets. */
const page = (fields) => {
  const fold = (text) => foldMap(text).folded;
  const { title = '', headings = [], summary = '', body = ['', ''], address = '' } = fields;
  return { title: fold(title), headings: headings.map(fold), summary: fold(summary), body: body.map(fold), address };
};
const pointsOf = (fields, query) => score(page(fields), termsOf(query))?.points ?? null;

test('scoring: every query word has to occur somewhere, and a title beats a heading beats the description beats the body', () => {
  assert.equal(pointsOf({ title: 'finder thumbnails' }, 'thumbnails svg'), null, 'a page without "svg" must not match "thumbnails svg"');
  assert.notEqual(pointsOf({ title: 'finder thumbnails', body: ['', 'svg'] }, 'thumbnails svg'), null, 'a word only in the unquoted remainder still counts');

  const inTitle = pointsOf({ title: 'finder thumbnails' }, 'thumbnails');
  const inHeading = pointsOf({ headings: ['finder thumbnails'] }, 'thumbnails');
  const inSummary = pointsOf({ summary: 'finder thumbnails' }, 'thumbnails');
  // the body pays per occurrence, but even many occurrences stay below the description
  const inBody = pointsOf({ body: ['thumbnails '.repeat(12), 'thumbnails'] }, 'thumbnails');
  assert.ok(inTitle > inHeading && inHeading > inSummary && inSummary > inBody && inBody > 0, `points: title ${inTitle}, heading ${inHeading}, summary ${inSummary}, body ${inBody}`);
  // a heading and a body hit together still stay below a title alone
  assert.ok(inTitle > pointsOf({ headings: ['thumbnails'], summary: 'thumbnails', body: ['thumbnails thumbnails thumbnails', ''] }, 'thumbnails'));
  // a word that starts a word counts a little more than one found inside a word
  assert.ok(pointsOf({ summary: 'thumbnails' }, 'thumb') > pointsOf({ summary: 'bigthumbnails' }, 'thumb'));
});

test('scoring: the English address adds a small bonus and the best heading is chosen for the link', () => {
  const plain = pointsOf({ body: ['kaldırma adımları', ''] }, 'uninstall kaldirma');
  assert.equal(plain, null, 'without the address the English word is missing');
  const withAddress = pointsOf({ body: ['kaldırma adımları', ''], address: 'uninstall' }, 'uninstall kaldirma');
  assert.ok(withAddress > 0);
  assert.ok(pointsOf({ body: ['theme', ''], address: 'theme' }, 'theme') > pointsOf({ body: ['theme', ''] }, 'theme'));
  assert.ok(pointsOf({ body: ['theme', ''], address: 'theme' }, 'theme') < pointsOf({ summary: 'theme' }, 'theme'));

  const headings = ['font size', 'theme and font', 'font and theme', 'colours'];
  assert.equal(score(page({ headings }), termsOf('theme font')).heading, 1, 'two headings hold both words; the first of them wins');
  assert.equal(score(page({ headings }), termsOf('colours')).heading, 3);
  assert.equal(score(page({ headings, title: 'theme' }), termsOf('theme')).heading, -1, 'a title holding every word links to the top of the page');
  assert.equal(score(page({ headings, title: 'theme' }), termsOf('theme font')).heading, 1, 'a word the title lacks sends the link to a heading');
  assert.equal(score(page({ headings, body: ['size', ''] }), termsOf('size')).heading, 0);
  assert.equal(score(page({ headings, body: ['window', ''] }), termsOf('window')).heading, -1);
});

test('ranking: best first, reading order on equal points, never more than the limit', () => {
  const entries = ['body', 'title', 'summary', 'heading'].map((where, order) => ({
    order,
    searchable: page(where === 'body' ? { body: ['quick look', ''] } : where === 'heading' ? { headings: ['quick look'] } : { [where]: 'quick look' }),
  }));
  assert.deepEqual(rank(entries, termsOf('look')).map(({ page: entry }) => entry.order), [1, 3, 2, 0]);

  const same = Array.from({ length: 12 }, (_, order) => ({ order, searchable: page({ title: 'settings' }) }));
  const listed = rank(same, termsOf('settings'));
  assert.equal(RESULT_LIMIT, 8);
  assert.deepEqual(listed.map(({ page: entry }) => entry.order), [0, 1, 2, 3, 4, 5, 6, 7]);
  assert.deepEqual(rank(same, termsOf('nowhere')), []);
});

test('quote window: opens shortly before the first match at a word boundary and never cuts a letter from its marks', () => {
  const words = Array.from({ length: 80 }, (_, i) => `word${i}`).join(' ');
  const focus = words.indexOf('word40');
  const [from, to] = quoteWindow(words, focus);
  assert.ok(from <= focus && focus - from <= QUOTE.before, `starts at ${from} for a match at ${focus}`);
  assert.ok(from === 0 || words[from - 1] === ' ', `starts inside a word: "${words.slice(from - 3, from + 3)}"`);
  assert.ok(to === words.length || words[to] === ' ', `ends inside a word: "${words.slice(to - 3, to + 3)}"`);
  assert.ok(to - from <= QUOTE.length && to > focus + 'word40'.length);

  assert.deepEqual(quoteWindow('short text', 6), [0, 10]);
  const nearEnd = quoteWindow(words, words.length - 3);
  assert.equal(nearEnd[1], words.length, 'a match at the very end keeps the end of the text');

  const devanagari = 'कि'.repeat(200);
  const [start, stop] = quoteWindow(devanagari, 101);
  assert.doesNotMatch(devanagari[start], /\p{Mark}/u, 'the quote starts on a vowel sign');
  assert.doesNotMatch(devanagari[stop], /\p{Mark}/u, 'the quote ends between a consonant and its vowel sign');
});

test('pieces: the window cut into plain and highlighted runs, with ranges clipped to it', () => {
  assert.deepEqual(piecesOf('abcdef', [[1, 2], [4, 6]], [0, 5]), [
    { text: 'a', marked: false }, { text: 'b', marked: true }, { text: 'cd', marked: false }, { text: 'e', marked: true },
  ]);
  assert.deepEqual(piecesOf('abcdef', [[0, 3]], [2, 6]), [{ text: 'c', marked: true }, { text: 'def', marked: false }]);
  assert.deepEqual(piecesOf('abc', []), [{ text: 'abc', marked: false }]);
  const text = 'Önizleme bölmesi ve önizleme';
  const pieces = piecesOf(text, rangesOf(foldMap(text), termsOf('onizleme')));
  assert.equal(pieces.map((piece) => piece.text).join(''), text);
  assert.deepEqual(pieces.filter((piece) => piece.marked).map((piece) => piece.text), ['Önizleme', 'önizleme']);
});
