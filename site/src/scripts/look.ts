// Appearance after the first paint. The inline script in <head> (src/layouts/Base.astro) has already applied the saved
// look, the system shade and the motion setting; this module handles what changes later: a pick in the header switch,
// and the system switching between light and dark or toggling Reduce Motion while the page stays open. The switch is a
// plain radio group, so focus, arrow keys and screen reader output come from the browser.
import { find, findAll, html } from './page';

const lightSystem = matchMedia('(prefers-color-scheme: light)');
const calmSystem = matchMedia('(prefers-reduced-motion: reduce)');

/** The shade a look means right now: "auto" follows the system. */
const shadeOf = (look: string) => (look === 'auto' ? (lightSystem.matches ? 'light' : 'dark') : look);

function applyLook(look: string) {
  html.dataset.look = look;
  html.dataset.shade = shadeOf(look);
}

export function lookSwitch() {
  const current = html.dataset.look ?? 'auto';
  findAll<HTMLInputElement>('.look input').forEach((radio) => { radio.checked = radio.value === current; });
  find('.look')?.addEventListener('change', ({ target }) => {
    const look = (target as HTMLInputElement).value;
    applyLook(look);
    try { localStorage.setItem(html.dataset.storage!, look); } catch { /* storage blocked: the pick lasts for this page only */ }
  });
}

/** Keeps the page in step with the system while it is open: the shade whenever the look is "auto", and the movement
 *  unless the address pinned it with ?movement=. */
export function followSystem() {
  lightSystem.addEventListener('change', () => applyLook(html.dataset.look ?? 'auto'));
  if (new URLSearchParams(location.search).has('movement')) return;
  calmSystem.addEventListener('change', () => { html.dataset.movement = calmSystem.matches ? 'still' : 'full'; });
}
