import { findAll, motionReduced } from './page';

/** Pointer glow for [data-glow] surfaces. The hovered element gets .lit and the custom properties --gx/--gy (pointer
 *  offset in px from its top-left corner); no other element does any work. The element's bounding box is measured on
 *  pointer entry and re-measured after any scroll. Disabled for touch input and when motion is reduced. */
export function glow() {
  if (motionReduced()) return;
  let moved = true; // set by scrolling: cached element positions are stale
  addEventListener('scroll', () => { moved = true; }, { passive: true, capture: true });
  for (const box of findAll('[data-glow]')) {
    let corner = { left: 0, top: 0 };
    const follow = (e: PointerEvent) => {
      if (e.pointerType === 'touch') return;
      if (moved) { corner = box.getBoundingClientRect(); moved = false; }
      box.style.setProperty('--gx', `${Math.round(e.clientX - corner.left)}px`);
      box.style.setProperty('--gy', `${Math.round(e.clientY - corner.top)}px`);
    };
    box.addEventListener('pointerenter', (e) => {
      if (e.pointerType === 'touch') return;
      moved = true;
      follow(e);
      box.classList.add('lit');
    });
    box.addEventListener('pointermove', follow, { passive: true });
    box.addEventListener('pointerleave', () => box.classList.remove('lit'));
  }
}
