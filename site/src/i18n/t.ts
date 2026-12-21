// Message lookup for one page. Each route stores the result of wordingFor() in Astro.locals.wording, and components ask
// it for texts by dotted path ("bar.docs"). A path the language has not translated falls back to English, and the
// wording remembers that, so the page can mark the English words with lang="en".
import { defaultLocale, localeOf } from './locales.mjs';
import { fillSlots, phrases } from './phrases.mjs';
import { productVars } from '../config.mjs';

type Values = Record<string, string | number>;

/** Which part of the site a page belongs to. Texts under `guide.` are only ever shown on docs pages. */
export type PageKind = 'site' | 'docs';

export interface Wording {
  lang: string;
  tag: string;
  /** Text at `path` with its {slots} filled from `values` and from the product facts ({app}, {macos}, …). */
  phrase: (path: string, values?: Values) => string;
  /** Whether the text at `path` on this page is the English fallback. */
  borrowed: (path: string) => boolean;
  /** Whether the language has its own translation at `path`. */
  has: (path: string) => boolean;
  /** Paths this kind of page can show that the language still lacks. */
  untranslated: string[];
}

// every message file flattened to path → text, loaded once per build
const byLanguage = new Map<string, Map<string, string>>();
for (const [file, tree] of Object.entries(import.meta.glob('./messages/*.json', { eager: true, import: 'default' }))) {
  const code = file.slice(file.lastIndexOf('/') + 1, -'.json'.length);
  byLanguage.set(code, new Map(phrases(tree as object)));
}
const english = byLanguage.get(defaultLocale)!;
const translated = (lang: string) => byLanguage.get(lang) ?? new Map<string, string>();

/** True once a language has translated at least one English path; English itself always qualifies. */
export const languageBegun = (lang: string) => [...translated(lang).keys()].some((path) => english.has(path));

/** The wording of one page: its language, and whether it is a docs page (only those show the `guide.` texts). */
export function wordingFor({ lang, kind = 'site' }: { lang: string; kind?: PageKind }): Wording {
  const own = translated(lang);
  const has = (path: string) => own.has(path);
  const relevant = (path: string) => kind === 'docs' || !path.startsWith('guide.');
  return {
    lang,
    tag: localeOf(lang).tag,
    has,
    borrowed: (path) => !has(path),
    untranslated: [...english.keys()].filter((path) => relevant(path) && !has(path)),
    phrase(path, values) {
      const text = own.get(path) ?? english.get(path);
      if (text === undefined) throw new Error(`src/i18n/messages/${defaultLocale}.json has no text at "${path}"`);
      return fillSlots(text, { ...productVars, ...values });
    },
  };
}
