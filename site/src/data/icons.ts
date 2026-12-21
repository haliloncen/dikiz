// Interface icons for buttons and fields, drawn in one style: a 24-unit grid, 2-unit strokes with round caps and joins,
// and fills only where a shape is half dark. They match the family drawings in src/components/FamilyIcon.astro.
const drawings = {
  // display with one half filled: follow the system
  system: '<rect x="3" y="4" width="18" height="13" rx="3"/><path d="M9 20.5h6"/><path d="M12 4v13H6a3 3 0 0 1-3-3V7a3 3 0 0 1 3-3Z" fill="currentColor" stroke="none"/>',
  // crescent and a small star: dark
  night: '<path d="M19.6 14.8A8.3 8.3 0 1 1 10 3.9a6.8 6.8 0 0 0 9.6 10.9Z"/><path d="M17.6 3.6v3.2M16 5.2h3.2"/>',
  // sun rising over the horizon: light
  day: '<path d="M6.5 16a5.5 5.5 0 0 1 11 0M3 16h18M8.5 20h7M12 4v2.6M4.9 8.6l1.8 1.5M19.1 8.6l-1.8 1.5"/>',
  // speech bubble holding a letter A: language
  language: '<path d="M6 3.8h12a3 3 0 0 1 3 3v7.4a3 3 0 0 1-3 3h-5.6l-4.6 3.6v-3.6H6a3 3 0 0 1-3-3V6.8a3 3 0 0 1 3-3Z"/><path d="m9.1 13.4 2.9-6.6 2.9 6.6M10.2 11.3h3.6"/>',
  // sheet whose top right corner is turned down, two ruled lines below: the documentation
  docs: '<path d="M7 3h6.5L19 8.5V18a3 3 0 0 1-3 3H7a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3Z"/><path d="M13.5 3.2v5.3h5.3M8 13h7M8 16.8h4.2"/>',
  // arrow into a tray: download
  download: '<path d="M12 3.5v11M7.3 10.2l4.7 4.7 4.7-4.7"/><path d="M4 16.8c.5 2.4 2.1 3.7 4.5 3.7h7c2.4 0 4-1.3 4.5-3.7"/>',
  // a triangle pointing right, filled: play the film
  play: '<path d="M8 5.2v13.6a1 1 0 0 0 1.5.86l11-6.8a1 1 0 0 0 0-1.72l-11-6.8A1 1 0 0 0 8 5.2Z" fill="currentColor"/>',
  // bulleted lines: page list
  list: '<path d="M9.5 6.5H20M9.5 12H20M9.5 17.5H20M4.7 6.5h.01M4.7 12h.01M4.7 17.5h.01"/>',
  lookup: '<circle cx="10.5" cy="10.5" r="6.3"/><path d="m15.3 15.3 5.2 5.2"/>',
  unfold: '<path d="m6 9.3 6 5.7 6-5.7"/>',
  // arrow pointing up to a bar: back to the top
  up: '<path d="M5 4.5h14M12 20V9M7.5 13.5 12 9l4.5 4.5"/>',
  // two overlapping sheets: copy
  copy: '<rect x="8" y="8" width="12.5" height="12.5" rx="3"/><path d="M15.8 4.9a3 3 0 0 0-2.7-1.6H6.3a3 3 0 0 0-3 3v6.8a3 3 0 0 0 1.6 2.7"/>',
};

export type IconName = keyof typeof drawings;

/** An icon as inline SVG in currentColor, aria-hidden because the control around it carries the accessible name. */
export const icon = (name: IconName, size = 18) =>
  `<svg class="icon" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${drawings[name]}</svg>`;
