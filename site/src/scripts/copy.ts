// Copy-to-clipboard buttons. The text comes from data-clip or, when that is empty, from the <pre> next to the button.
// Each button contains both labels (data-when="before" / "after"), so the confirmation is already translated.
import { find, findAll } from './page';

const CONFIRMED_FOR = 1500;

export function armCopyButtons() {
  if (!find('[data-clip]')) return;
  // Separate live region for the confirmation: a text change inside a labelled button is not reliably announced.
  const spoken = document.createElement('p');
  spoken.className = 'spoken-only';
  spoken.setAttribute('role', 'status');
  document.body.append(spoken);

  const running = new WeakMap<HTMLElement, number>();
  const confirm = (button: HTMLElement, copied: boolean) => {
    for (const label of findAll('[data-when]', button)) {
      const now = (label.dataset.when === 'after') === copied;
      label.hidden = !now;
      if (now) spoken.textContent = copied ? label.textContent : '';
    }
    button.classList.toggle('copied', copied);
  };

  document.addEventListener('click', async ({ target }) => {
    const button = target instanceof Element ? target.closest<HTMLElement>('[data-clip]') : null;
    if (!button) return;
    const text = button.dataset.clip || find('pre', button.parentElement!)?.textContent?.trimEnd();
    if (!text) return;
    // clipboard write denied or unavailable: stay silent rather than show a misleading confirmation
    if (!(await navigator.clipboard?.writeText(text).then(() => true, () => false))) return;
    confirm(button, true);
    clearTimeout(running.get(button));
    running.set(button, window.setTimeout(confirm, CONFIRMED_FOR, button, false));
  });
}
