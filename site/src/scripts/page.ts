// DOM helpers shared by the client scripts.

/** The root element, which carries the state CSS depends on: data-look, data-shade, data-movement, .js and .paused. */
export const html = document.documentElement;

export function find<Found extends HTMLElement>(selector: string, inside: ParentNode = document): Found | null {
  return inside.querySelector<Found>(selector);
}

export function findAll<Found extends HTMLElement>(selector: string, inside: ParentNode = document): Found[] {
  return Array.from(inside.querySelectorAll<Found>(selector));
}

/** Live check for reduced motion; re-evaluated on every call because the preference can change at runtime. */
export const motionReduced = () => html.dataset.movement === 'still';
