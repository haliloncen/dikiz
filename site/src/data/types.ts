// Supported file types, loaded from src/data/types.json (made from the app's catalog, ../Catalog/*.yaml, by
// scripts/types.mjs), and the type tables built from them for the docs and the feature pages.
import list from './types.json';
import { families, released } from './families.mjs';
import type { Wording } from '../i18n/t';

export interface FileType {
  id: string;
  /** Family id on the site, see src/data/families.mjs. */
  family: string;
  /** Extensions (".md", ".tar.gz"); `@binary`, `@text`, `@folder` and `@code` stand for types claimed by kind. */
  extensions: string[];
  /** Exact file names ("Dockerfile", ".gitignore"). */
  names?: string[];
  /** Kept by the catalog for a later version: no extension of the app shows it yet. */
  later?: boolean;
}

export const fileTypes = list as FileType[];

/** Types of one family: those the released app shows first, then the later ones, catalog order within each. */
export function typesOf(family: string): FileType[] {
  if (!families.includes(family)) throw new Error(`Unknown family ${family}`);
  const all = fileTypes.filter((type) => type.family === family);
  return [...all.filter(released), ...all.filter((type) => !released(type))];
}

/** Coverage numbers of the released app for one family, or for the whole app without an argument: type count,
 *  distinct extensions (".md") and distinct extensions together with exact file names ("Dockerfile"). Types marked
 *  Later are not counted: the app does not show them yet. */
export function counts(family?: string) {
  const types = (family ? typesOf(family) : fileTypes).filter(released);
  const extensions = new Set(types.flatMap((type) => type.extensions.filter((e) => !e.startsWith('@'))));
  const names = new Set(types.flatMap((type) => type.names ?? []));
  return { types: types.length, extensions: extensions.size, names: new Set([...extensions, ...names]).size };
}

const escape = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

/** HTML table of a family's types in the page language (name, extensions, and the version that brings it: 1.0 or
 *  Later); untranslated cells get lang="en". */
export function typesTable(family: string, wording: Pick<Wording, 'phrase' | 'borrowed'>): string {
  const { phrase, borrowed } = wording;
  const words = (key: string) => (borrowed(key) ? `<span lang="en">${escape(phrase(key))}</span>` : escape(phrase(key)));
  const rows = typesOf(family).map((type) => {
    const name = `types.names.${type.id}`;
    const exts = [...type.extensions, ...(type.names ?? [])].map((e) => (e.startsWith('@') ? `<span class="tok">${words(`types.tokens.${e.slice(1)}`)}</span>` : `<code>${escape(e)}</code>`)).join(' ');
    const when = released(type) ? 'first' : 'later';
    return `<tr id="type-${type.id}"><th scope="row"${borrowed(name) ? ' lang="en"' : ''}>${escape(phrase(name))}</th><td class="exts">${exts}</td><td><span class="wave ${when}">${words(`types.when.${when}`)}</span></td></tr>`;
  });
  return `<div class="scroller types"><table><thead><tr><th scope="col">${words('types.type')}</th><th scope="col">${words('types.extensions')}</th><th scope="col">${words('types.wave')}</th></tr></thead><tbody>${rows.join('')}</tbody></table></div>`;
}
