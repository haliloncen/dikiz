// Text normalisation for search, so that "dugme" matches "Düğme" and full-width "ＳＶＧ" matches "svg". Used on the
// index at build time (docs-search.ts); the browser folds the same way one character at a time, keeping track of where
// each folded letter came from (foldMap() in scripts/lookup-core.ts).

/** Lowercases, applies NFKD and strips combining marks (accents, vowel signs); dotless ı becomes i. */
export function bareLetters(text: string): string {
  const apart = text.toLowerCase().normalize('NFKD');
  return apart.replace(/\p{Mark}+/gu, '').replaceAll('ı', 'i');
}
