// Translation checker for the message files (src/i18n/messages/<lang>.json) and the docs pages
// (src/content/docs/<lang>/<slug>.md), both measured against English. Workflow for translators: I18N.md.
//
//   npm run i18n                         rewrite the _progress block (status, untranslated paths) of every language file
//   npm run i18n -- --only de,fr         the same, limited to the listed languages, so parallel translators do not collide
//   npm run check:i18n                   exit 1 on any error, and when English or Turkish is incomplete
//   npm run check:i18n -- --complete de  additionally require German to be complete
//
// Errors: a path that English lacks; an empty text; {slots} or inline tags that differ from the English text; a docs
// page with no English original, or whose section, order, type tables, {slots}, code blocks or screenshots differ from
// it; a link to a docs page that does not exist. Untranslated texts and pages are not errors: the site falls back to
// English and tells the reader.
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { basename, extname } from 'node:path';
import { defaultLocale, localeCodes, localeOf } from '../src/i18n/locales.mjs';
import { phrases } from '../src/i18n/phrases.mjs';

const messagesDir = new URL('../src/i18n/messages/', import.meta.url);
const docsDir = new URL('../src/content/docs/', import.meta.url);

/** Language codes given after `flag` as one comma-separated argument ("--only de,fr"); [] when the flag is absent. */
function codesAfter(flag) {
  const at = process.argv.indexOf(flag);
  if (at === -1) return [];
  return (process.argv[at + 1] ?? '').split(',').map((code) => code.trim()).filter((code) => code !== '');
}
const checkOnly = process.argv.includes('--check');
const only = codesAfter('--only');
/** Languages that must be complete: English and Turkish always, plus any named with --complete. */
const finished = new Set(['en', 'tr', ...codesAfter('--complete')]);
const unknown = [...only, ...finished].find((code) => !localeCodes.includes(code));
if (unknown) {
  console.error(`unknown language "${unknown}"; the languages are ${localeCodes.join(', ')}`);
  process.exit(2);
}

/** Error lines collected during the run and printed together at the end. */
const issues = [];
const flag = (line) => issues.push(line);

// ---- message files ---------------------------------------------------------------------------------------------

const fileOf = (lang) => new URL(`${lang}.json`, messagesDir);
/** Parsed message file of a language, or {} when it has none yet. */
const loadTree = (lang) => (existsSync(fileOf(lang)) ? JSON.parse(readFileSync(fileOf(lang), 'utf8')) : {});
/** English texts by path, the reference for every other language. */
const englishTexts = new Map(phrases(loadTree(defaultLocale)));

/** How often each {slot} and each inline tag (<b>, </b>, <code>…) occurs in a text. Grammar moves them around, so only
 *  the counts are compared, never the positions. */
function markupCounts(text) {
  const counts = new Map();
  const count = (token) => counts.set(token, (counts.get(token) ?? 0) + 1);
  for (const [, name] of text.matchAll(/\{([A-Za-z0-9_]+)\}/g)) count(`{${name}}`);
  for (const [, slash, name] of text.matchAll(/<(\/?)([a-z]+)>/g)) count(`<${slash}${name}>`);
  return counts;
}

/** A canonical, readable form of markupCounts(): tokens in code-point order, "×n" after repeated ones. */
const markupKey = (text) => [...markupCounts(text)]
  .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
  .map(([token, times]) => (times > 1 ? `${token}×${times}` : token))
  .join(' ');

/** Compares one language's messages with English: the errors found, and the English paths it has not translated. */
function auditMessages(lang) {
  const theirs = new Map(phrases(loadTree(lang)));
  const faults = [];
  for (const [path, text] of theirs) {
    const original = englishTexts.get(path);
    if (original === undefined) faults.push(`"${path}" is a text English does not have`);
    else if (text.trim() === '') faults.push(`"${path}" is left empty`);
    else {
      const want = markupKey(original), got = markupKey(text);
      if (want !== got) faults.push(`"${path}": markup ${got || '(none)'} differs from English ${want || '(none)'}`);
    }
  }
  const lacking = [...englishTexts.keys()].filter((path) => !theirs.has(path));
  return { faults, lacking };
}

/** One-word state of a language: complete, partial or untranslated. */
function statusOf(lacking) {
  if (lacking.length === 0) return 'complete';
  return lacking.length < englishTexts.size ? 'partial' : 'untranslated';
}

/** Writes a new _progress block at the top of a language file; the texts after it keep their order and values. */
function recordProgress(lang, lacking) {
  const { _progress: stale, ...texts } = loadTree(lang);
  const record = { name: localeOf(lang).name, status: statusOf(lacking) };
  if (lacking.length > 0) record.missing = lacking;
  writeFileSync(fileOf(lang), JSON.stringify({ _progress: record, ...texts }, null, 2) + '\n');
}

// ---- docs pages --------------------------------------------------------------------------------------------------

/** Slugs (file names without .md) of the docs pages a language has. */
function docsOf(lang) {
  const folder = new URL(`${lang}/`, docsDir);
  const slugs = [];
  if (!existsSync(folder)) return slugs;
  for (const entry of readdirSync(folder, { withFileTypes: true })) {
    if (entry.isFile() && extname(entry.name) === '.md') slugs.push(basename(entry.name, '.md'));
  }
  return slugs;
}

/** A docs page split into its front-matter fields (surrounding double quotes removed) and its body, with HTML comments
 *  (notes for editors) stripped. */
function readDoc(lang, slug) {
  const source = readFileSync(new URL(`${lang}/${slug}.md`, docsDir), 'utf8');
  const fields = {};
  const close = source.startsWith('---\n') ? source.indexOf('\n---\n', 3) : -1;
  if (close !== -1) {
    for (const line of source.slice(4, close).split('\n')) {
      const colon = line.indexOf(':');
      const key = line.slice(0, colon);
      if (colon < 1 || !/^\w+$/.test(key)) continue;
      const value = line.slice(colon + 1).trim();
      fields[key] = value.length > 1 && value.startsWith('"') && value.endsWith('"') ? value.slice(1, -1) : value;
    }
  }
  const text = close === -1 ? source : source.slice(close + '\n---\n'.length);
  return { fields, text: text.replace(/<!--[\s\S]*?-->/g, '') };
}

/** The parts a translation must keep identical to English, each reduced to one comparable string. */
function kept(text) {
  const found = (pattern) => [...text.matchAll(pattern)].map((match) => match[1]);
  return {
    'type tables': found(/<div data-types="([a-z0-9-]+)"><\/div>/g).join(' '),
    placeholders: [...new Set(found(/(\{(?:app|macos|tap|group|bundle|version)\})/g))].sort().join(' '),
    'code blocks': String((text.match(/^\s*```/gm) ?? []).length / 2),
    screenshots: found(/\]\(\/shots\/([a-z0-9-]+)\.webp/g).sort().join(' '),
  };
}

/** Slugs of the docs pages a text links to; a bare /docs/ (the docs home) is skipped. */
const docsLinks = (text) => [...text.matchAll(/\]\(\/docs\/([a-z0-9-]*)\/?(?:#[^)]*)?\)/g)].map((match) => match[1]).filter(Boolean);

const englishDocs = docsOf(defaultLocale);
const englishPages = new Map(englishDocs.map((slug) => [slug, readDoc(defaultLocale, slug)]));
const linksCheck = (where, text) => {
  for (const slug of docsLinks(text)) if (!englishPages.has(slug)) flag(`${where} links to /docs/${slug}/, and there is no such page`);
};
for (const [slug, { text }] of englishPages) linksCheck(`en/${slug}.md`, text);

/** Checks each docs page of a language against its English original, records the differences, returns the slugs. */
function auditDocs(lang) {
  const docs = docsOf(lang);
  for (const slug of docs) {
    const where = `${lang}/${slug}.md`;
    const original = englishPages.get(slug);
    if (!original) { flag(`${where} translates nothing: there is no en/${slug}.md`); continue; }
    const page = readDoc(lang, slug);
    for (const field of ['section', 'order']) {
      if (page.fields[field] !== original.fields[field]) flag(`${where}: ${field} must be "${original.fields[field]}" as in English, not "${page.fields[field]}"`);
    }
    for (const field of ['title', 'description']) if (!page.fields[field]) flag(`${where}: the ${field} is empty or missing`);
    const ours = kept(page.text), theirs = kept(original.text);
    for (const [what, value] of Object.entries(theirs)) {
      if (ours[what] !== value) flag(`${where}: ${what} differ from English (here "${ours[what]}", English "${value}")`);
    }
    linksCheck(where, page.text);
  }
  return docs;
}

// ---- report ------------------------------------------------------------------------------------------------------

// one summary row per language; languages that must be complete get an error for anything still missing
const table = [];
for (const lang of localeCodes.filter((code) => code !== defaultLocale && (only.length === 0 || only.includes(code)))) {
  const { faults, lacking } = auditMessages(lang);
  for (const fault of faults) flag(`${lang}: ${fault}`);
  const docs = auditDocs(lang);
  const pagesLacking = englishDocs.filter((slug) => !docs.includes(slug));
  if (finished.has(lang)) {
    if (lacking.length > 0) flag(`${lang} may lack nothing, yet ${lacking.length} of its texts ${lacking.length === 1 ? 'is' : 'are'} still English (npm run i18n -- --only ${lang} lists them under _progress.missing)`);
    if (pagesLacking.length > 0) flag(`${lang} may lack nothing, yet it has no ${pagesLacking.map((slug) => `${slug}.md`).join(', ')}`);
  }
  table.push(`${lang.padEnd(9)}${statusOf(lacking).padEnd(14)}${`${englishTexts.size - lacking.length}/${englishTexts.size}`.padStart(9)} texts ${`${englishDocs.length - pagesLacking.length}/${englishDocs.length}`.padStart(7)} docs pages`);
  if (!checkOnly) recordProgress(lang, lacking);
}

console.log(table.join('\n'));
if (issues.length > 0) {
  console.error(`\n${issues.map((line) => `- ${line}`).join('\n')}\n\n${issues.length} ${issues.length === 1 ? 'problem' : 'problems'} in the translations`);
  process.exitCode = 1;
}
