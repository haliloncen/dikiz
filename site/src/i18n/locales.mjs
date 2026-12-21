// Site languages. The lowercase code is used everywhere a language appears: URL prefix (/pt-br/), message file name and
// docs folder; the BCP 47 tag is derived from it, only the endonym is spelled out. The array order is the order of the
// language menu: English and Turkish (the authoring languages) first, then the rest grouped by script and sorted by
// endonym within each script.
const ownNames = {
  en: 'English', tr: 'Türkçe',
  id: 'Bahasa Indonesia', cs: 'Čeština', de: 'Deutsch', es: 'Español', fr: 'Français', it: 'Italiano',
  nl: 'Nederlands', pl: 'Polski', 'pt-br': 'Português (Brasil)', sv: 'Svenska', vi: 'Tiếng Việt',
  ru: 'Русский', uk: 'Українська',
  hi: 'हिन्दी',
  ko: '한국어', ja: '日本語', 'zh-hans': '简体中文', 'zh-hant': '繁體中文',
};

/** Source language for all translations; served without a URL prefix. */
export const defaultLocale = 'en';

const englishName = new Intl.DisplayNames(defaultLocale, { type: 'language', languageDisplay: 'standard' });

/** Language records: `code`, BCP 47 `tag` for lang/hreflang (pt-br → pt-BR), `name` (endonym), `english` (English name). */
export const locales = Object.entries(ownNames).map(([code, name]) => {
  const [tag] = Intl.getCanonicalLocales(code);
  return { code, tag, name, english: englishName.of(tag) };
});

export const localeCodes = Object.keys(ownNames);

/** Codes of the languages that get a URL prefix, i.e. every language except English. */
export const translations = localeCodes.filter((code) => code !== defaultLocale);

/** Looks up a language by code and throws on an unknown code, which fails the build. */
export function localeOf(code) {
  const found = locales.find((locale) => locale.code === code);
  if (!found) throw new Error(`"${code}" is not a language of this site (src/i18n/locales.mjs)`);
  return found;
}

/** Home address of a language. It ends with a slash, as all addresses here do, so a relative path can be appended. */
export const homeHref = (code) => (code === defaultLocale ? '/' : `/${code}/`);
