// Hero tabs: each file row in the mock Finder list is a tab and the Quick Look panel is its tab panel. Autoplay advances
// to the next file on a timer, but only while the panel is on screen, the document is visible and motion is allowed.
// Any click or key press on the tabs, or switching on Reduce Motion, ends autoplay for the rest of the visit.
import { find, findAll, html, motionReduced } from './page';

const STEP = 4200;

export function startPeek() {
  const peek = find('#peek');
  if (!peek) return;
  const tabs = findAll<HTMLButtonElement>('[role="tab"]', peek);
  // the file's name in the panel's title and its facts in the Dikiz bar under the preview
  const titles = findAll<HTMLElement>('.qltitle [data-for], .qlfoot [data-for]', peek);
  let current = 0, timer = 0, stopped = false;

  const show = (i: number, focus = false) => {
    current = (i + tabs.length) % tabs.length;
    tabs.forEach((tab, j) => {
      const on = j === current;
      tab.setAttribute('aria-selected', String(on));
      tab.tabIndex = on ? 0 : -1;
      const pane = document.getElementById(tab.getAttribute('aria-controls')!);
      if (pane) pane.hidden = !on;
    });
    const id = tabs[current].dataset.peek;
    titles.forEach((t) => (t.hidden = t.dataset.for !== id));
    peek.dataset.showing = id;
    if (focus) tabs[current].focus();
  };

  const running = () => !stopped && !motionReduced() && !document.hidden && peek.dataset.onscreen === 'yes';
  const schedule = () => {
    clearTimeout(timer);
    if (running()) timer = window.setTimeout(() => { show(current + 1); schedule(); }, STEP);
  };
  const stop = () => { stopped = true; clearTimeout(timer); };

  tabs.forEach((tab, i) => tab.addEventListener('click', () => { stop(); show(i); }));
  peek.addEventListener('keydown', (e) => {
    if (!(e.target as Element).closest('[role="tab"]')) return;
    if (e.key === 'ArrowDown' || e.key === 'ArrowRight') { stop(); show(current + 1, true); e.preventDefault(); }
    else if (e.key === 'ArrowUp' || e.key === 'ArrowLeft') { stop(); show(current - 1, true); e.preventDefault(); }
    else if (e.key === 'Home') { stop(); show(0, true); e.preventDefault(); }
    else if (e.key === 'End') { stop(); show(tabs.length - 1, true); e.preventDefault(); }
  });
  peek.addEventListener('pointerdown', stop, { once: true });
  peek.addEventListener('onscreenchange', schedule);
  document.addEventListener('visibilitychange', schedule);
  new MutationObserver(schedule).observe(html, { attributes: true, attributeFilter: ['data-movement'] });
  show(0);
}
