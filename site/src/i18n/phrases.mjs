// Shared message-file helpers for the site (t.ts) and the translation checker (scripts/i18n.mjs). A message file is a
// nested object such as { "bar": { "get": "Download" } }; each string is addressed by its dotted path, "bar.get".

/** Flattens a message tree into [path, text] pairs. Keys beginning with an underscore are metadata and are skipped. */
export function* phrases(tree, above = '') {
  for (const name of Object.keys(tree)) {
    if (name[0] === '_') continue;
    const here = above + name;
    if (typeof tree[name] === 'string') yield [here, tree[name]];
    else yield* phrases(tree[name], `${here}.`);
  }
}

/** Replaces {slots} that have a value in `values`; slots without one are left as is for a later pass. */
export const fillSlots = (text, values) => text.replace(/\{(\w+)\}/g, (slot, name) => String(values[name] ?? slot));
