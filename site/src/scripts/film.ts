// The film's facade (src/components/Film.astro): nothing is asked of YouTube until the visitor presses Play. The click
// replaces the poster with the youtube-nocookie.com player named in data-player, started by that click. A click with a
// modifier key, or a middle click, keeps its usual meaning and opens the film's page on YouTube.
import { findAll } from './page';

export function armFilm() {
  for (const frame of findAll('[data-player]')) {
    const play = frame.querySelector<HTMLAnchorElement>('.film-play');
    if (!play) continue;
    play.addEventListener('click', (event) => {
      if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      const player = document.createElement('iframe');
      player.src = frame.dataset.player!;
      player.title = frame.dataset.title ?? '';
      player.allow = 'autoplay; encrypted-media; picture-in-picture; fullscreen';
      player.allowFullscreen = true;
      player.referrerPolicy = 'strict-origin-when-cross-origin';
      frame.replaceChildren(player);
      frame.classList.add('playing');
      player.focus();
    });
  }
}
