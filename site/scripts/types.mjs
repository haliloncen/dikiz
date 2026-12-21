// Regenerates src/data/types.json from the app's own type catalog (../Catalog/<family>.yaml, the files the app's
// extensions are generated from), so that the site lists exactly the types and extensions the released app handles.
//
// The build reads only the committed src/data/types.json; `npm test` checks that it is what this script makes of the
// catalog, so a catalog change without `npm run types` fails the site's tests.
//
//   npm run types            regenerate src/data/types.json
//   npm run types -- --check exit 1 if src/data/types.json is out of date
//
// Each output row: the type's id, its site family (src/data/families.mjs maps the catalog's twelve families onto the
// site's nine groups), `extensions` (".md"; a file name pattern such as "*.tar.gz" as ".tar.gz"), `names` (exact file
// names: "Dockerfile", ".gitignore"), tokens for types claimed by kind rather than by name ("@folder"), and `later` for a
// type the catalog keeps for a later version (no extension of the app shows it yet). Display names are not copied: they
// are translatable messages under `types.names.<id>`.
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { parse } from 'yaml';
import { byCatalogFamily, byId, families, laterWave, tokensByType } from '../src/data/families.mjs';

const catalog = new URL('../../Catalog/', import.meta.url);
const out = new URL('../src/data/types.json', import.meta.url);
const check = process.argv.includes('--check');

/** The rows of src/data/types.json, in catalog order (file by file, alphabetically; types as listed). */
export function typesFromCatalog() {
  if (!existsSync(catalog)) throw new Error(`no catalog at ${catalog.pathname}`);
  const files = readdirSync(catalog).filter((name) => name.endsWith('.yaml')).sort();
  const rows = [];
  for (const file of files) {
    const doc = parse(readFileSync(new URL(file, catalog), 'utf8'));
    if (!doc?.family) continue; // system-types.yaml: macOS's own declarations, not a family
    for (const type of doc.types ?? []) {
      const family = byId[type.id] ?? byCatalogFamily[doc.family];
      if (!families.includes(family)) throw new Error(`${type.id}: no site family for the catalog family "${doc.family}" (src/data/families.mjs)`);
      const later = type.wave === laterWave;
      if (later && (type.preview || type.thumbnail)) throw new Error(`${type.id}: kept for later, yet ${type.preview ?? type.thumbnail} shows it`);
      const extensions = [...(type.extensions ?? []).map((e) => `.${e}`), ...(type.filename_patterns ?? []).map((p) => p.replace(/^\*/, ''))];
      const names = [...(type.filenames ?? [])];
      const tokens = extensions.length + names.length === 0 ? tokensByType[type.id] : [];
      if (!tokens?.length && extensions.length + names.length === 0) throw new Error(`${type.id}: no extension, no file name and no token (src/data/families.mjs)`);
      rows.push({ id: type.id, family, extensions: [...extensions, ...tokens], ...(names.length ? { names } : {}), ...(later ? { later } : {}) });
    }
  }
  return rows;
}

/** The text of src/data/types.json: one row per line group, short arrays on one line. */
export function typesText(rows) {
  return JSON.stringify(rows, null, 1).replace(/\[\n\s+("[^\]]*?)\n\s*\]/g, (_, inner) => `[${inner.replace(/\n\s*/g, ' ')}]`) + '\n';
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const rows = typesFromCatalog();
  const text = typesText(rows);
  if (check) {
    const now = existsSync(out) ? readFileSync(out, 'utf8') : '';
    if (now !== text) {
      console.error('src/data/types.json is not what the catalog says; run npm run types');
      process.exit(1);
    }
    console.log(`types.json matches the catalog: ${rows.length} types`);
  } else {
    writeFileSync(out, text);
    console.log(`wrote src/data/types.json: ${rows.length} types`);
  }
}
