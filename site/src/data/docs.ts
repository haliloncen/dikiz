// Docs catalogue: the list of pages, their reading order, and which file serves a page in a given language.
// Each page is src/content/docs/<language>/<slug>.md and comes into existence with its English file. Translations follow
// at their own pace; meanwhile readers of other languages see the English article at their own language's address.
import { getCollection, type CollectionEntry } from 'astro:content';
import { homeSection, sections } from './docs-sections.mjs';
import { defaultLocale, homeHref, localeCodes } from '../i18n/locales.mjs';
import { fillProduct } from '../config.mjs';

type Entry = CollectionEntry<'docs'>;

/** Slug of the docs landing page. */
const HOME = 'index';

/** Address of a docs page in a language; with no slug, the docs landing page. */
export const guideHref = (lang: string, slug = HOME) => (slug === HOME ? `${homeHref(lang)}docs/` : `${homeHref(lang)}docs/${slug}/`);

export interface GuidePage {
  slug: string;
  /** True for the docs landing page. */
  home: boolean;
  /** Language of the address and of the UI around the article. */
  lang: string;
  /** Language of the article itself: the reader's, or English while untranslated. */
  bodyLang: string;
  /** Languages that have a translation of this page. */
  writtenIn: string[];
  href: string;
  section: string;
  title: string;
  summary: string;
  draft: boolean;
  /** Astro's rendered Markdown, which src/data/docs-html.ts turns into the article. */
  source: string;
  /** h2 and h3 headings, for the on-page outline and the search index. */
  headings: { id: string; text: string; level: number }[];
}

/** Language and slug of a docs entry, parsed from filePath rather than the id, because Astro shortens <lang>/index.md to
 *  the id "<lang>" and the slug "index" would be lost. Anything that does not fit fails the build with a reason. */
function placeOf(entry: Entry): { lang: string; slug: string } {
  const where = entry.filePath ?? entry.id;
  const refuse = (why: string): never => { throw new Error(`${where}: ${why}`); };
  const [file = '', lang = ''] = where.split('/').slice(-2).reverse();
  const slug = file.replace(/\.md$/, '');
  if (!localeCodes.includes(lang)) refuse(`a docs page lies in the folder of its language, and "${lang}" is none (src/i18n/locales.mjs)`);
  if (/[^a-z0-9-]/.test(slug)) refuse('the file name becomes the address: small letters, digits and dashes only');
  if ((slug === HOME) !== (entry.data.section === homeSection)) refuse(`"section: ${homeSection}" belongs to ${HOME}.md and to no other page; the rest choose from ${sections.join(', ')}`);
  return { lang, slug };
}

/** All docs entries loaded once into a slug → language → entry map. Fails when a slug has no English file or when the
 *  landing page is missing. */
async function readFiles(): Promise<Map<string, Map<string, Entry>>> {
  const placed = (await getCollection('docs')).map((entry) => ({ entry, ...placeOf(entry) }));
  const bySlug = new Map<string, Map<string, Entry>>();
  for (const { entry, lang, slug } of placed) {
    if (!bySlug.has(slug)) bySlug.set(slug, new Map());
    bySlug.get(slug)!.set(lang, entry);
  }
  for (const [slug, versions] of bySlug) {
    if (!versions.has(defaultLocale)) throw new Error(`src/content/docs/${[...versions.keys()][0]}/${slug}.md: there is no ${defaultLocale}/${slug}.md that it could be a translation of`);
  }
  if (!bySlug.has(HOME)) throw new Error(`src/content/docs/${defaultLocale}/${HOME}.md, the docs home, is missing`);
  return bySlug;
}

/** The docs pages for one language in reading order: landing page first, then each section in turn. */
export async function guidePages(lang: string): Promise<GuidePage[]> {
  const inOrder = [homeSection, ...sections];
  const pages = [...(await readFiles())].map(([slug, versions]) => {
    const bodyLang = versions.has(lang) ? lang : defaultLocale;
    const { data, rendered } = versions.get(bodyLang)!;
    // ordering comes from the English front matter only, so a translated file cannot move its page in the sidebar
    const { section, order } = versions.get(defaultLocale)!.data;
    const page: GuidePage = {
      slug, lang, bodyLang, section,
      home: slug === HOME,
      writtenIn: localeCodes.filter((code) => versions.has(code)),
      href: guideHref(lang, slug),
      title: fillProduct(data.title),
      summary: fillProduct(data.description),
      draft: data.draft,
      source: rendered?.html ?? '',
      headings: (rendered?.metadata?.headings ?? [])
        .filter(({ depth }) => depth === 2 || depth === 3)
        .map(({ slug: id, text, depth }) => ({ id, text: fillProduct(text), level: depth })),
    };
    return { page, order, part: inOrder.indexOf(section) };
  });
  pages.sort((one, other) => one.part - other.part || one.order - other.order || (one.page.slug < other.page.slug ? -1 : 1));
  return pages.map(({ page }) => page);
}

/** Pages grouped by section for the sidebar and the landing page; empty sections are omitted. */
export const bySection = (pages: GuidePage[]) =>
  sections.map((id) => ({ id, pages: pages.filter((page) => page.section === id) })).filter((group) => group.pages.length > 0);

/** Static paths for every docs page in every language; the English and [lang] docs routes differ only by this call. */
export async function docsRoutes(langs: string[]) {
  const routes = [];
  for (const lang of langs) {
    const pages = await guidePages(lang);
    // a rest parameter of undefined gives the bare /docs/ address for the landing page
    for (const page of pages) routes.push({ params: { lang, slug: page.home ? undefined : page.slug }, props: { page, pages } });
  }
  return routes;
}
