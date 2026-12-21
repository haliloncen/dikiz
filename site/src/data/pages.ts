// Addresses of the non-docs pages in every language.
import { families } from './families.mjs';
import { homeHref, localeCodes } from '../i18n/locales.mjs';

/** Page path relative to a language's root; '' is the home page. */
export const sitePaths = ['', ...families.map((f) => `features/${f}/`), 'changelog/', 'about/'];

/** Full address of a page in a language, e.g. /features/code/ for English and /tr/features/code/ for Turkish. */
export const pageHref = (lang: string, path = '') => `${homeHref(lang)}${path}`;
export const featureHref = (lang: string, family: string) => pageHref(lang, `features/${family}/`);

/** Builds a code → address map by calling `addressIn` for every language. */
export function perLanguage(hrefFor: (lang: string) => string): Record<string, string> {
  const hrefs: Record<string, string> = {};
  for (const lang of localeCodes) hrefs[lang] = hrefFor(lang);
  return hrefs;
}
