// The parts of docs search that need no page: folding with a record of where every folded unit came from, query words,
// the points a page earns, highlight ranges and the quote window. Nothing here touches the DOM or imports another
// module, so tests/lookup.test.mjs loads this file into Node as it is.

/**
 * Folded text plus, for each UTF-16 unit of it, the source character that produced the unit: `begin[k]` is where that
 * character starts in the source and `end[k]` where it stops. One Hangul syllable becomes three jamo that all point back
 * to the same syllable; a Devanagari vowel sign produces nothing and so owns no unit at all.
 */
export interface FoldMap {
  folded: string;
  begin: number[];
  end: number[];
  sourceLength: number;
}

const MARKS = /\p{Mark}+/gu;

/** A single source character in its search form. Characters are folded one at a time, which agrees with
 *  bareLetters() in src/data/letters.ts folding a whole string at once; the unit tests compare the two on every docs page. */
function foldChar(char: string): string {
  const code = char.charCodeAt(0);
  if (code < 0x80) return code >= 0x41 && code <= 0x5a ? String.fromCharCode(code | 0x20) : char;
  return char.toLowerCase().normalize('NFKD').replace(MARKS, '').replaceAll('ı', 'i');
}

export function foldMap(source: string): FoldMap {
  const parts: string[] = [];
  const begin: number[] = [];
  const end: number[] = [];
  let offset = 0;
  for (const char of source) {
    const folded = foldChar(char);
    const after = offset + char.length;
    for (let unit = 0; unit < folded.length; unit++) {
      begin.push(offset);
      end.push(after);
    }
    parts.push(folded);
    offset = after;
  }
  return { folded: parts.join(''), begin, end, sourceLength: source.length };
}

/** The distinct words of a query in search form, longest first, so a short word found inside a longer one never splits
 *  the longer one's highlight. */
export function termsOf(query: string): string[] {
  const words = new Set(foldMap(query).folded.split(/\s+/u).filter((word) => word !== ''));
  return [...words].sort((a, b) => b.length - a.length);
}

/** The English words of a docs address: "/tr/docs/enable-extensions/" gives "enable extensions", the docs home "". */
export function addressWords(href: string): string {
  const parts = href.split('/').filter((part) => part !== '');
  const docs = parts.lastIndexOf('docs');
  return parts.slice(docs + 1).join(' ').replaceAll('-', ' ');
}

// ---- scoring --------------------------------------------------------------------------------------------------------

/** One page in search form: every field already folded. */
export interface Searchable {
  title: string;
  headings: string[];
  summary: string;
  /** The quotable text and the unquoted remainder of the page. */
  body: string[];
  /** addressWords() of the page, so English words find a translated page too. */
  address: string;
}

/**
 * What a query word earns in each place. A place counts once per word, except the body, where every occurrence pays up to
 * `bodyCap` times. The steps are wide enough that a word in a title outranks the same word in all the lower places
 * together, and the address only ever tips a tie.
 */
export const WEIGHTS = {
  title: 32,
  heading: 10,
  summary: 5,
  body: 1,
  bodyCap: 3,
  address: 0.5,
  /** Factor for a word that begins a word of the place instead of sitting inside one. */
  wordStart: 1.25,
};

export type Weights = typeof WEIGHTS;

const LETTER = /[\p{L}\p{N}]/u;

/** How often `word` occurs in `place` (at most `cap` times counted) and whether any occurrence begins a word. */
function occurrences(place: string, word: string, cap: number): { count: number; opening: boolean } {
  let count = 0;
  let opening = false;
  for (let at = place.indexOf(word); at !== -1 && count < cap; at = place.indexOf(word, at + word.length)) {
    count++;
    if (at === 0 || !LETTER.test(place[at - 1])) opening = true;
  }
  return { count, opening };
}

export interface Score {
  points: number;
  /** Index of the heading that holds the most query words, the first such heading on a tie. -1 when no heading holds
   *  one, and also when the title holds them all: then the page itself is the answer and the link opens its top. */
  heading: number;
}

/** Points of one page for a query, or null when some query word occurs nowhere on it. */
export function score(page: Searchable, terms: string[], weights: Weights = WEIGHTS): Score | null {
  const shareOf = (found: { count: number; opening: boolean }) => (found.count === 0 ? 0 : found.opening ? weights.wordStart : 1);
  const wordsPerHeading = page.headings.map(() => 0);
  let points = 0;
  for (const term of terms) {
    const inTitle = shareOf(occurrences(page.title, term, 1));
    const inHeadings = page.headings.map((heading) => shareOf(occurrences(heading, term, 1)));
    const inSummary = shareOf(occurrences(page.summary, term, 1));
    const inAddress = shareOf(occurrences(page.address, term, 1));
    let bodyCount = 0;
    let bodyOpening = false;
    for (const part of page.body) {
      const found = occurrences(part, term, weights.bodyCap - bodyCount);
      bodyCount += found.count;
      bodyOpening ||= found.opening;
    }
    const bestHeading = Math.max(0, ...inHeadings);
    if (!inTitle && !bestHeading && !inSummary && !bodyCount && !inAddress) return null;
    inHeadings.forEach((share, index) => { if (share) wordsPerHeading[index]++; });
    points += weights.title * inTitle + weights.heading * bestHeading + weights.summary * inSummary
      + weights.body * bodyCount * (bodyOpening ? weights.wordStart : 1) + weights.address * inAddress;
  }
  let heading = -1;
  if (!terms.every((term) => page.title.includes(term))) {
    wordsPerHeading.forEach((count, index) => { if (count > 0 && (heading === -1 || count > wordsPerHeading[heading])) heading = index; });
  }
  return { points, heading };
}

/** How many results the box lists at most. */
export const RESULT_LIMIT = 8;

/** Pages that hold every query word, best first; equal points keep the reading order of the index. */
export function rank<Page extends { searchable: Searchable }>(pages: Page[], terms: string[], limit = RESULT_LIMIT, weights: Weights = WEIGHTS) {
  const scored: { page: Page; points: number; heading: number; order: number }[] = [];
  pages.forEach((page, order) => {
    const result = score(page.searchable, terms, weights);
    if (result) scored.push({ page, order, ...result });
  });
  scored.sort((a, b) => b.points - a.points || a.order - b.order);
  return scored.slice(0, limit);
}

// ---- highlighting and quoting ---------------------------------------------------------------------------------------

/** A half-open stretch [from, to) of the source text. */
export type Range = [from: number, to: number];

/**
 * Where the query words occur, as ranges of the source text behind `map`, sorted and merged where they touch. A match
 * that ends inside a Hangul syllable still covers the whole syllable, and one that ends before stripped marks (a vowel
 * sign, an accent typed as a separate character) takes those marks along, so a highlight never splits a cluster.
 */
export function rangesOf(map: FoldMap, terms: string[]): Range[] {
  const found: Range[] = [];
  for (const term of terms) {
    if (term === '') continue;
    for (let at = map.folded.indexOf(term); at !== -1; at = map.folded.indexOf(term, at + term.length)) {
      const after = at + term.length;
      const nextStart = after < map.folded.length ? map.begin[after] : map.sourceLength;
      found.push([map.begin[at], Math.max(map.end[after - 1], nextStart)]);
    }
  }
  found.sort((a, b) => a[0] - b[0]);
  const merged: Range[] = [];
  for (const [from, to] of found) {
    const last = merged.at(-1);
    if (last && from <= last[1]) last[1] = Math.max(last[1], to);
    else merged.push([from, to]);
  }
  return merged;
}

/** Characters a quote should not start with or end right before: combining marks and the second half of a surrogate pair. */
const isTrailing = (text: string, index: number) => {
  const unit = text.charCodeAt(index);
  return (unit >= 0xdc00 && unit <= 0xdfff) || /\p{Mark}/u.test(text[index] ?? '');
};

/** Length of a result's quote in UTF-16 units, how much of it comes before the first match, and how far an end may move
 *  to reach a space. */
export const QUOTE = { length: 170, before: 40, snap: 14 };

/**
 * The part of `text` worth quoting around offset `focus`: it begins a little before `focus` and ends `QUOTE.length`
 * later. Both ends move to a nearby space when there is one (no spaces in Chinese or Japanese) and otherwise off any
 * combining mark, so neither end cuts a letter in two.
 */
export function quoteWindow(text: string, focus: number, quote = QUOTE): Range {
  if (text.length <= quote.length) return [0, text.length];
  let from = Math.max(0, focus - quote.before);
  let to = Math.min(text.length, from + quote.length);
  if (to === text.length) from = to - quote.length;
  if (from > 0) {
    const space = text.indexOf(' ', from - 1);
    if (space !== -1 && space < focus && space - from < quote.snap) from = space + 1;
    else while (from < focus && isTrailing(text, from)) from++;
  }
  if (to < text.length) {
    const space = text.lastIndexOf(' ', to);
    if (space > focus && to - space < quote.snap) to = space;
    else while (to > from && isTrailing(text, to)) to--;
  }
  return [from, to];
}

/** A run of text and whether it is highlighted. */
export interface Piece {
  text: string;
  marked: boolean;
}

/** The window [from, to) of `text` cut into plain and highlighted runs according to `ranges`, which are clipped to it. */
export function piecesOf(text: string, ranges: Range[], [from, to]: Range = [0, text.length]): Piece[] {
  const pieces: Piece[] = [];
  let cursor = from;
  for (const [start, stop] of ranges) {
    const a = Math.max(start, cursor);
    const b = Math.min(stop, to);
    if (b <= a) continue;
    if (a > cursor) pieces.push({ text: text.slice(cursor, a), marked: false });
    pieces.push({ text: text.slice(a, b), marked: true });
    cursor = b;
  }
  if (cursor < to) pieces.push({ text: text.slice(cursor, to), marked: false });
  return pieces;
}
