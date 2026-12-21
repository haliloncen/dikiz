// The product film on YouTube (README, "The film"). Setting `youtubeId` is the one line that puts it on the site.
//
// While `youtubeId` is '' the site shows no film anywhere. Once it holds an id, the homepage's hero shows our own poster
// with a Play button (src/components/Film.astro). Until the visitor presses Play, nothing at all is asked of YouTube:
// the click puts a youtube-nocookie.com player in the poster's place (src/scripts/film.ts). Without scripts the button
// is a plain link to the film's page on YouTube.

export interface Film {
  /** The film's id on YouTube: the 11 characters after `watch?v=`. '' while there is no film. */
  youtubeId: string;
  /** Our own still, 16:9, under public/ (1280 × 720 WebP, under 200 KB). */
  poster: string;
  /** The film's length as people read it, such as "1:04"; '' leaves it off the button. */
  length: string;
  /** The language the film speaks, as a site language code. Pages in other languages say so beside the poster. */
  spoken: string;
  /** The film's title on YouTube, for the homepage's VideoObject (structured data); it stays in the film's language. */
  title: string;
  /** One or two sentences about the film, in the film's language, for the VideoObject. */
  summary: string;
  /** Its length as ISO 8601, such as "PT1M2S"; agrees with `length`. */
  duration: string;
  /** The day it went up on YouTube, YYYY-MM-DD. */
  uploaded: string;
  /** The same still as `poster`, as JPEG, for readers of the structured data that take no WebP. */
  posterJpeg: string;
}

export const film: Film = {
  youtubeId: 'xcP4PvdGHzY',
  poster: '/img/film-poster.webp',
  length: '1:00',
  spoken: 'en',
  title: 'Dikiz: Quick Look for everything Finder can\'t show',
  summary: 'Dikiz is a free and open source Quick Look extension for macOS. Select a file in Finder, press Space, and see inside the files macOS cannot preview: 3D prints, Markdown, code, configuration files with their secrets masked, data, diagrams, archives, fonts and media.',
  duration: 'PT1M',
  uploaded: '2026-12-21',
  posterJpeg: '/img/film-poster.jpg',
};

const youtubeIdShape = /^[\w-]{11}$/;

/** The id the site shows, or null while there is none. An id of the wrong shape stops the build. */
export function filmId(config: Film = film): string | null {
  const id = config.youtubeId.trim();
  if (id === '') return null;
  if (!youtubeIdShape.test(id)) throw new Error(`src/data/video.ts: "${id}" is not a YouTube id (11 letters, digits, - or _)`);
  return id;
}

/** The player the click loads: YouTube's privacy-enhanced host, started by that click, in the page's language. */
export const playerSrc = (id: string, lang: string) =>
  `https://www.youtube-nocookie.com/embed/${encodeURIComponent(id)}?autoplay=1&rel=0&playsinline=1&hl=${encodeURIComponent(lang)}`;

/** The film's own page on YouTube: where the Play link goes when scripts are off. */
export const watchHref = (id: string) => `https://www.youtube.com/watch?v=${encodeURIComponent(id)}`;

/** The player address without the click's parameters: the VideoObject's embedUrl. Search engines read it; no page loads it. */
export const embedHref = (id: string) => `https://www.youtube-nocookie.com/embed/${encodeURIComponent(id)}`;
