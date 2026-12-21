// Minimal HTML tree used only to post-process the docs, i.e. the HTML Astro renders from Markdown. That input is well
// formed, so the parser is strict instead of forgiving: a mismatched closing tag throws. Text and attribute values stay
// in their escaped source form (&amp; remains &amp;); use escapeHtml() for strings coming from anywhere else.

export interface Element { tag: string; attrs: Record<string, string>; inside: Node[] }
/** A tree node: text or element. */
export type Node = string | Element;

const childless = new Set(['br', 'col', 'hr', 'img', 'input', 'source', 'wbr']);
/** Inline elements; every other element acts as a word boundary when text is extracted. */
const inLine = new Set(['a', 'b', 'code', 'del', 'em', 'i', 'kbd', 'mark', 'small', 'span', 'strong', 'sub', 'sup', 'wbr']);

export const escapeHtml = (text: string) => text.replace(/[&<>"]/g, (sign) => `&#${sign.charCodeAt(0)};`);

/** Creates an element node, skipping attributes whose value is undefined. */
export function make(tag: string, attrs: Record<string, string | undefined>, ...inside: Node[]): Element {
  return { tag, inside, attrs: Object.fromEntries(Object.entries(attrs).filter(([, value]) => value !== undefined)) as Record<string, string> };
}

// alternatives, in order: comment, end tag, start tag with its attributes, run of text
const token = /<!--[^]*?-->|<\/(?<closes>[a-z][\w-]*)\s*>|<(?<opens>[a-z][\w-]*)(?<rest>(?:"[^"]*"|'[^']*'|[^"'>])*)>|[^<]+|</gi;
const attribute = /(?<name>[^\s=/"']+)(?:\s*=\s*(?:"(?<double>[^"]*)"|'(?<single>[^']*)'|(?<bare>\S+)))?/g;

/** Parses an HTML string into nodes, discarding comments. */
export function parseHtml(html: string): Node[] {
  const all = make('', {});
  const open = [all];
  for (const { 0: text, groups = {} } of html.matchAll(token)) {
    const parent = open[open.length - 1];
    if (groups.opens) {
      const element = make(groups.opens.toLowerCase(), {});
      for (const { groups: found = {} } of groups.rest.matchAll(attribute)) element.attrs[found.name] = (found.double ?? found.single ?? found.bare ?? '').replaceAll('"', '&quot;');
      parent.inside.push(element);
      if (!childless.has(element.tag) && !groups.rest.endsWith('/')) open.push(element);
    } else if (groups.closes) {
      if (parent.tag !== groups.closes.toLowerCase()) throw new Error(`</${groups.closes}> stands where <${parent.tag || 'nothing'}> is open`);
      open.pop();
    } else if (!text.startsWith('<!--')) parent.inside.push(text);
  }
  if (open.length > 1) throw new Error(`<${open[open.length - 1].tag}> is never closed`);
  return all.inside;
}

/** Serialises nodes back to an HTML string. */
export function printHtml(nodes: Node[]): string {
  let html = '';
  for (const node of nodes) {
    if (typeof node === 'string') { html += node; continue; }
    html += `<${node.tag}`;
    for (const [name, value] of Object.entries(node.attrs)) html += ` ${name}="${value}"`;
    html += childless.has(node.tag) ? '>' : `>${printHtml(node.inside)}</${node.tag}>`;
  }
  return html;
}

const named: Record<string, string> = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };
const readable = (text: string) => text.replace(/&(?:#x([0-9a-f]+)|#(\d+)|(\w+));/gi, (entity, hex, decimal, name) =>
  hex || decimal ? String.fromCodePoint(hex ? parseInt(hex, 16) : Number(decimal)) : named[name] ?? entity);

/** Plain text of nodes as a screen reader would announce it: tags, buttons and aria-hidden content are left out. */
export function wordsOf(nodes: Node[]): string {
  const read = (node: Node): string => {
    if (typeof node === 'string') return readable(node);
    if (node.tag === 'button' || node.attrs['aria-hidden'] === 'true') return '';
    const words = node.inside.map(read).join('');
    return inLine.has(node.tag) ? words : ` ${words} `;
  };
  return nodes.map(read).join('').replace(/\s+/g, ' ').trim();
}
