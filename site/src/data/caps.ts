// Capitals by CSS follow the language of the element: in Turkish (and Azerbaijani) text-transform: uppercase turns
// "i" into "İ", so "Quick Look" would read "QUİCK LOOK". The names of products keep their own (English) capitals:
// inside a text set in capitals they are wrapped in lang="en", where the English rules apply.

/** Languages whose capitals differ from English for the Latin letters of the product names. */
const dottedI = new Set(['tr', 'az']);

/** Product names that the site writes in Latin letters and that have an "i" in them. The site's tests know this list
 *  (tests/static.test.mjs, `productNames`). */
const names = ['Quick Look', 'Finder', 'GitHub'];

/** An HTML text (already escaped) to be set in capitals: in a language with a dotted capital I, each product name is
 *  wrapped in <span lang="en" translate="no">; elsewhere the text is returned as it is. */
export function englishNames(html: string, lang: string): string {
  if (!dottedI.has(lang.split('-')[0])) return html;
  return html.replace(new RegExp(`\\b(${names.map((name) => name.replace(/ /g, '\\s')).join('|')})\\b`, 'g'), '<span lang="en" translate="no">$1</span>');
}
