// Viewport tracking. .rise blocks get .risen once, on first entry, which plays their reveal. [data-onscreen] elements
// receive data-onscreen="yes"/"no" and an onscreenchange event on every transition, so animations can pause off screen.
import { findAll, html } from './page';

/** IntersectionObserver wrapper: calls `report` whenever an element enters or leaves the viewport expanded by `margin`. */
function watch(elements: HTMLElement[], margin: string, report: (element: HTMLElement, inView: boolean, stop: () => void) => void) {
  const watcher = new IntersectionObserver((changes) => {
    for (const { target, isIntersecting } of changes) report(target as HTMLElement, isIntersecting, () => watcher.unobserve(target));
  }, { rootMargin: margin });
  for (const element of elements) watcher.observe(element);
}

export function followView() {
  // trigger 10% above the bottom edge so the reveal is still running when the block becomes properly visible
  watch(findAll('.rise'), '0px 0px -10%', (block, inView, stop) => {
    if (!inView) return;
    block.classList.add('risen');
    stop();
  });

  // 80px of lead so animations are already running when they scroll in
  watch(findAll('[data-onscreen]'), '80px', (part, inView) => {
    part.dataset.onscreen = inView ? 'yes' : 'no';
    part.dispatchEvent(new Event('onscreenchange'));
  });

  const pause = () => { html.classList.toggle('paused', document.hidden); };
  document.addEventListener('visibilitychange', pause);
  pause();
}
