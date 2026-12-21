// File families shown on the site, in display order. Each gets a homepage card and a feature page at /features/<id>/;
// their texts live under the message keys `families.<id>.*` and `features.<id>.*`.
export const families = ['markdown', 'code', '3d-printing', 'archives', 'data', 'media', 'books', 'diagrams', 'text'];

// From the app's catalog to the site: the catalog's twelve families (one preview extension each, ../Catalog/<family>.yaml)
// go onto the site's nine groups by `byCatalogFamily`, unless the type's id appears in `byId`, which overrides it.
// scripts/types.mjs applies this when it writes src/data/types.json.
export const byCatalogFamily = {
  markdown: 'markdown',
  code: 'code',
  print3d: '3d-printing',
  archive: 'archives',
  package: 'archives',
  data: 'data',
  media: 'media',
  design: 'media',
  ebook: 'books',
  diagram: 'diagrams',
  plain: 'text',
  folder: 'text',
};
export const byId = {
  comics: 'books',
  logs: 'text',
  diff: 'text',
  'diagnostic-reports': 'text',
  'chess-pgn': 'text',
  latex: 'markdown',
  torrent: 'archives',
  'profiles-vpn': 'archives',
  mermaid: 'diagrams',
  subtitles: 'markdown',
  'build-names': 'code',
  playlists: 'media',
};

/** The catalog's wave of the types no extension shows yet: labelled "Later" on the site, and left out of the counts. */
export const laterWave = 'M5';

/** Whether a type is in the released app (the catalog does not keep it for later). */
export const released = (type) => !type.later;

/** Types the catalog claims by kind rather than by extension or name: what their tables show instead, rendered via
 *  `types.tokens.<name>`. */
export const tokensByType = { folder: ['@folder'], 'catch-all': ['@binary', '@text'], 'code-generic': ['@code'] };
