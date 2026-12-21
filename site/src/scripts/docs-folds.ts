// Collapsible docs navigation: the page list (behind the Menu button on narrow screens) and the on-page outline (above
// the article on anything narrower than the widest layout). CSS decides at which widths the toggle exists and hides the
// list while aria-expanded is false; this script only flips that state.
import { find, findAll } from './page';

export function folds() {
  for (const button of findAll<HTMLButtonElement>('[aria-controls][aria-expanded]:is(.contents-button, .outline button)')) {
    const list = document.getElementById(button.getAttribute('aria-controls')!);
    if (!list) continue;
    const open = (yes: boolean) => button.setAttribute('aria-expanded', String(yes));
    button.addEventListener('click', () => open(button.getAttribute('aria-expanded') !== 'true'));
    // following a link inside a collapsible list collapses it again so it does not cover the destination
    list.addEventListener('click', ({ target }) => {
      if (target instanceof Element && target.closest('a') && button.getClientRects().length > 0) open(false);
    });
  }
}

/** Highlights the outline entry for the section in view, i.e. the last heading that has scrolled under the header. */
export function outlineFollows() {
  const links = findAll<HTMLAnchorElement>('.outline a');
  const parts = links.map((link) => document.getElementById(decodeURIComponent(link.hash.slice(1))));
  if (!links.length) return;
  const header = find('.masthead .strip');
  let marked: HTMLAnchorElement | undefined;
  let waiting = false;
  const mark = () => {
    waiting = false;
    const line = (header?.getBoundingClientRect().bottom ?? 0) + innerHeight / 5;
    let reading = 0;
    parts.forEach((part, i) => { if (part && part.getBoundingClientRect().top <= line) reading = i; });
    if (marked === links[reading]) return;
    marked?.removeAttribute('aria-current');
    marked = links[reading];
    marked.setAttribute('aria-current', 'location');
  };
  // throttle to one update per animation frame
  addEventListener('scroll', () => {
    if (waiting) return;
    waiting = true;
    requestAnimationFrame(mark);
  }, { passive: true });
  mark();
}
