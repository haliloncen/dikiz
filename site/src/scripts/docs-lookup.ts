// The docs search box. The field is an ARIA combobox and the dropdown a listbox of at most eight pages; focus never
// leaves the field, the highlighted option is named by aria-activedescendant. Everything the box shows is derived from
// one state object in render(), which builds the options with createElement. The index of the page's language
// (data-search-file) is downloaded on first focus or typing and fetched again later if that download failed. The
// matching, scoring and highlight ranges live in lookup-core.ts.
import { addressWords, foldMap, piecesOf, quoteWindow, rangesOf, rank, termsOf, type FoldMap, type Range, type Searchable } from './lookup-core';

/** One page as src/data/docs-search.ts writes it into search.json. */
interface IndexEntry {
  href: string;
  title: string;
  section: string;
  summary: string;
  headings: { id: string; text: string }[];
  text: string;
  further: string;
}

/** An index entry with its fold maps worked out once, right after the download. */
interface Prepared {
  entry: IndexEntry;
  title: FoldMap;
  summary: FoldMap;
  text: FoldMap;
  headings: FoldMap[];
  searchable: Searchable;
}

interface Result {
  page: Prepared;
  /** Index of the matching heading the result jumps to, or -1 for the top of the page. */
  heading: number;
}

interface State {
  /** The field's text the current results answer. */
  query: string;
  terms: string[];
  results: Result[];
  /** Highlighted option, -1 when there is none. */
  active: number;
  /** Whether the dropdown may show; it shows once a query has been answered. */
  open: boolean;
  answered: boolean;
}

/** Pause after the last keystroke before searching. */
const TYPING_PAUSE_MS = 90;

function prepare(entry: IndexEntry): Prepared {
  const title = foldMap(entry.title);
  const summary = foldMap(entry.summary);
  const text = foldMap(entry.text);
  const headings = entry.headings.map((heading) => foldMap(heading.text));
  return {
    entry, title, summary, text, headings,
    searchable: {
      title: title.folded,
      headings: headings.map((map) => map.folded),
      summary: summary.folded,
      body: [text.folded, entry.further],
      address: addressWords(entry.href),
    },
  };
}

const targetOf = ({ page, heading }: Result) =>
  heading === -1 ? page.entry.href : `${page.entry.href}#${encodeURIComponent(page.entry.headings[heading].id)}`;

/** An element with a class name and, optionally, plain text. */
function element<Tag extends keyof HTMLElementTagNameMap>(tag: Tag, className: string, text?: string): HTMLElementTagNameMap[Tag] {
  const node = document.createElement(tag);
  node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

/** Text with the given ranges wrapped in <mark>, as a list of Text and <mark> nodes; `part` limits it to a stretch,
 *  and `cut` adds an ellipsis on each side where the stretch stops short of the whole text. */
function highlighted(text: string, ranges: Range[], part: Range = [0, text.length], cut = false): Node[] {
  const nodes: Node[] = piecesOf(text, ranges, part).map(({ text: run, marked }) =>
    marked ? element('mark', '', run) : document.createTextNode(run));
  if (cut && part[0] > 0) nodes.unshift(document.createTextNode('…'));
  if (cut && part[1] < text.length) nodes.push(document.createTextNode('…'));
  return nodes;
}

class LookupBox {
  private readonly box: HTMLElement;
  private readonly field: HTMLInputElement;
  private readonly panel: HTMLElement;
  private readonly list: HTMLElement;
  private readonly nothing: HTMLElement;
  private readonly status: HTMLElement;
  private readonly indexFile: string;
  private readonly nothingText: string;
  private readonly countText: string;

  private state: State = { query: '', terms: [], results: [], active: -1, open: false, answered: false };
  private index: Promise<Prepared[]> | null = null;
  /** Number of the latest search; an answer that arrives for an earlier number is dropped. */
  private ticket = 0;
  private pause: ReturnType<typeof setTimeout> | undefined;
  /** What render() last put on screen, so it rebuilds options and status only when those change. */
  private builtFor: Result[] | null = null;
  private shownActive = -1;
  private announced = '';

  constructor(box: HTMLElement) {
    this.box = box;
    this.field = box.querySelector('input')!;
    this.panel = box.querySelector<HTMLElement>('.lookup-panel')!;
    this.list = box.querySelector<HTMLElement>('[role="listbox"]')!;
    this.nothing = box.querySelector<HTMLElement>('.lookup-nothing')!;
    this.status = box.querySelector<HTMLElement>('[role="status"]')!;
    this.indexFile = box.dataset.searchFile!;
    this.nothingText = box.dataset.nothing ?? '';
    this.countText = box.dataset.listed ?? '';
  }

  listen() {
    const { field, list, box } = this;
    field.addEventListener('focus', () => {
      this.loadIndex().catch(() => {});
      if (this.state.answered) this.update({ open: true });
    });
    field.addEventListener('click', () => { if (this.state.answered && !this.state.open) this.update({ open: true }); });
    field.addEventListener('input', () => {
      this.loadIndex().catch(() => {});
      clearTimeout(this.pause);
      this.pause = setTimeout(() => void this.search(), TYPING_PAUSE_MS);
    });
    field.addEventListener('keydown', (event) => this.key(event));
    // A press on an option must not take focus from the field, or the dropdown would close before the click lands.
    list.addEventListener('mousedown', (event) => event.preventDefault());
    list.addEventListener('pointermove', (event) => {
      const option = event.target instanceof Element ? event.target.closest<HTMLElement>('[role="option"]') : null;
      const index = Number(option?.dataset.slot ?? -1);
      if (index >= 0 && index !== this.state.active) this.update({ active: index });
    });
    list.addEventListener('click', () => this.update({ open: false }));
    box.addEventListener('focusout', (event) => {
      if (!(event.relatedTarget instanceof Node && box.contains(event.relatedTarget))) this.update({ open: false });
    });
    document.addEventListener('pointerdown', (event) => {
      if (this.state.open && !(event.target instanceof Node && box.contains(event.target))) this.update({ open: false });
    });
    document.addEventListener('keydown', (event) => this.slash(event));
  }

  /** The prepared index, downloading it on the first call; a failed download is forgotten so the next call tries again. */
  private loadIndex(): Promise<Prepared[]> {
    if (!this.index) {
      const loading = fetch(this.indexFile).then(async (reply) => {
        if (!reply.ok) throw new Error(`${this.indexFile}: HTTP ${reply.status}`);
        return ((await reply.json()) as IndexEntry[]).map(prepare);
      });
      loading.catch(() => { if (this.index === loading) this.index = null; });
      this.index = loading;
    }
    return this.index;
  }

  private async search() {
    clearTimeout(this.pause);
    const query = this.field.value;
    const terms = termsOf(query);
    const ticket = ++this.ticket;
    if (terms.length === 0) {
      this.update({ query, terms, results: [], active: -1, open: false, answered: false });
      return;
    }
    let pages: Prepared[];
    try {
      pages = await this.loadIndex();
    } catch {
      if (ticket === this.ticket) this.update({ query, terms, results: [], active: -1, open: false, answered: false });
      return;
    }
    if (ticket !== this.ticket) return;
    const results = rank(pages, terms).map(({ page, heading }) => ({ page, heading }));
    this.update({ query, terms, results, active: results.length > 0 ? 0 : -1, open: document.activeElement === this.field, answered: true });
  }

  private key(event: KeyboardEvent) {
    const { results, active, open, answered } = this.state;
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      if (results.length === 0) return;
      event.preventDefault();
      const step = event.key === 'ArrowDown' ? 1 : -1;
      this.update({ open: true, active: open ? (active + step + results.length) % results.length : Math.max(active, 0) });
    } else if (event.key === 'Enter') {
      event.preventDefault();
      void this.follow();
    } else if (event.key === 'Escape') {
      // handled here in full, so the browser does not also empty the search field on its own
      event.preventDefault();
      if (open && answered) this.update({ open: false });
      else if (this.field.value !== '') {
        this.field.value = '';
        void this.search();
      } else this.field.blur();
    }
  }

  /** Enter: answer a query typed during the pause first, then go to the highlighted result. */
  private async follow() {
    if (this.field.value !== this.state.query) await this.search();
    const chosen = this.state.results[this.state.active];
    if (!chosen) return;
    if (!this.state.open) {
      this.update({ open: true });
      return;
    }
    this.update({ open: false });
    location.assign(targetOf(chosen));
  }

  /** The / key puts the cursor in the search field, unless someone is typing into a field already. */
  private slash(event: KeyboardEvent) {
    if (event.key !== '/' || event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey) return;
    const target = event.target;
    if (target instanceof HTMLElement && (target.isContentEditable || target.closest('input, textarea, select'))) return;
    event.preventDefault();
    this.field.focus();
    this.field.select();
  }

  private update(change: Partial<State>) {
    this.state = { ...this.state, ...change };
    this.render();
  }

  private render() {
    const { results, active, open, answered, query } = this.state;
    const visible = open && answered;
    this.panel.hidden = !visible;
    this.field.setAttribute('aria-expanded', String(visible && results.length > 0));

    if (this.builtFor !== results) {
      this.list.replaceChildren(...results.map((result, slot) => this.option(result, slot)));
      this.builtFor = results;
      this.shownActive = -1;
      this.panel.scrollTop = 0;
    }
    const options = Array.from(this.list.children) as HTMLElement[];
    options.forEach((option, slot) => {
      option.classList.toggle('is-active', slot === active);
      option.setAttribute('aria-selected', String(slot === active));
    });
    const current = visible ? options[active] : undefined;
    if (current) this.field.setAttribute('aria-activedescendant', current.id);
    else this.field.removeAttribute('aria-activedescendant');
    if (current && active !== this.shownActive) this.reveal(current);
    this.shownActive = current ? active : -1;

    const missing = answered && results.length === 0 ? this.nothingText.replace('{query}', query.trim()) : '';
    this.nothing.hidden = missing === '';
    this.nothing.textContent = missing;
    const count = new Intl.NumberFormat(document.documentElement.lang || undefined).format(results.length);
    const message = !answered ? '' : missing || this.countText.replace('{count}', count);
    if (message !== this.announced) {
      this.status.textContent = message;
      this.announced = message;
    }
  }

  /** Scrolls the dropdown, and only the dropdown, so `option` is fully inside it. */
  private reveal(option: HTMLElement) {
    const top = option.offsetTop;
    const bottom = top + option.offsetHeight;
    if (top < this.panel.scrollTop) this.panel.scrollTop = top;
    else if (bottom > this.panel.scrollTop + this.panel.clientHeight) this.panel.scrollTop = bottom - this.panel.clientHeight;
  }

  /** One result: title, the section and matching heading, and a quote around the first match in the page text. */
  private option(result: Result, slot: number): HTMLAnchorElement {
    const { page, heading } = result;
    const { terms } = this.state;
    const link = element('a', 'hit');
    link.id = `lookup-option-${slot}`;
    link.href = targetOf(result);
    link.tabIndex = -1;
    link.dataset.slot = String(slot);
    link.setAttribute('role', 'option');

    const title = element('span', 'hit-title');
    title.append(...highlighted(page.entry.title, rangesOf(page.title, terms)));
    link.append(title);

    if (page.entry.section !== '' || heading !== -1) {
      const place = element('span', 'hit-place');
      if (page.entry.section !== '') place.append(element('span', 'hit-section', page.entry.section));
      if (heading !== -1) {
        const name = element('span', 'hit-heading');
        name.append(...highlighted(page.entry.headings[heading].text, rangesOf(page.headings[heading], terms)));
        place.append(name);
      }
      link.append(place);
    }

    const quote = element('span', 'hit-quote');
    const inText = rangesOf(page.text, terms);
    if (inText.length > 0) {
      quote.append(...highlighted(page.entry.text, inText, quoteWindow(page.entry.text, inText[0][0]), true));
    } else if (page.entry.summary !== '') {
      quote.append(...highlighted(page.entry.summary, rangesOf(page.summary, terms)));
    } else {
      quote.append(...highlighted(page.entry.text, [], quoteWindow(page.entry.text, 0), true));
    }
    link.append(quote);
    return link;
  }
}

/** Starts the search box of a docs page, if the page has one. */
export function mountLookup() {
  const box = document.querySelector<HTMLElement>('.lookup[data-search-file]');
  if (box) new LookupBox(box).listen();
}
