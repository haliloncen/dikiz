// Builds the docs search index: one JSON file per language, generated with the site and downloaded by the browser on the
// first search. Searching happens entirely in the browser; queries are never sent anywhere.
import { guidePages } from './docs';
import { docsText } from './docs-html';
import { wordsOf } from './html';
import { bareLetters } from './letters';
import { wordingFor } from '../i18n/t';

export interface IndexedPage {
  href: string;
  title: string;
  /** Translated section name; empty for the docs home. */
  section: string;
  summary: string;
  headings: { id: string; text: string }[];
  /** Opening part of the page text, kept verbatim so results can quote it. */
  text: string;
  /** Remaining words not already in `text`, normalised to bare letters: searchable but never quoted. */
  further: string;
}

/**
 * Byte budget for the verbatim part of each page. UTF-8 needs one byte per Latin letter, two per Cyrillic and three per
 * Devanagari, so a character limit would make some languages' index files several times the English size. A byte limit
 * keeps every file well under the 200 KB the tests allow.
 */
const READABLE_BYTES = 5 * 1024;

/** End of the verbatim part: the byte limit, moved back to the start of the word it would cut. */
function readableEnd(text: string, tag: string): number {
  const { read } = new TextEncoder().encodeInto(text, new Uint8Array(READABLE_BYTES));
  if (read === text.length) return read;
  return new Intl.Segmenter(tag, { granularity: 'word' }).segment(text).containing(read)!.index;
}

/** Index entries for one language, one per docs page, in reading order. */
export async function searchEntries(lang: string): Promise<IndexedPage[]> {
  const wording = wordingFor({ lang, kind: 'docs' });
  return (await guidePages(lang)).map((page) => {
    const words = wordsOf(docsText(page, wording));
    const end = readableEnd(words, wording.tag);
    const quotable = bareLetters(words.slice(0, end));
    const further = new Set(bareLetters(words.slice(end)).split(' ').filter((word) => !quotable.includes(word)));
    return {
      href: page.href,
      title: page.home ? wording.phrase('guide.title') : page.title,
      section: page.home ? '' : wording.phrase(`guide.sections.${page.section}`),
      summary: page.summary,
      headings: page.headings.map(({ id, text }) => ({ id, text })),
      text: words.slice(0, end).trimEnd(),
      further: [...further].join(' '),
    };
  });
}

/** File name of the index inside each language's docs folder. The two search.json routes under src/pages write it there,
 *  and the docs shelf passes its address to the browser. */
export const SEARCH_FILE = 'search.json';

/** The index of one language as a JSON response, shared by both search.json routes. */
export const searchFileResponse = async (lang: string) => Response.json(await searchEntries(lang));
