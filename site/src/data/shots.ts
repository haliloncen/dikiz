// App screenshots, addressed by the ids listed in SHOTS.md. Lookup order: public/shots/<lang>/<id>.webp for the page
// language, then public/shots/<id>.webp, and finally the stand-in public/shots/<id>.placeholder.svg. Captures are made
// on a Retina display and shown at 2x density.
import { existsSync, readFileSync } from 'node:fs';
import { webpSize } from './webp';

export interface ShotFile {
  src: string;
  /** Display size in CSS pixels. */
  width: number;
  height: number;
  /** Set when no capture exists yet and the placeholder SVG is used. */
  placeholder: boolean;
}

type PixelSize = readonly [wide: number, high: number];

/** Device pixels per CSS pixel in the captures (Retina, 2x). */
const CSS_PER_PICTURE_PIXEL = 0.5;

/** Maps a site address to its file in public/ (builds run from the site folder). */
const fileAt = (address: string) => `${process.cwd()}/public${address}`;

/** CSS display size for an image of the given pixel size. */
const drawnSize = ([wide, high]: PixelSize) => ({
  width: Math.round(wide * CSS_PER_PICTURE_PIXEL),
  height: Math.round(high * CSS_PER_PICTURE_PIXEL),
});

/** Pixel size of a placeholder SVG, taken from its viewBox (origin 0 0). */
function placeholderPixels(address: string): PixelSize {
  const found = /viewBox="0 0 (\d+) (\d+)"/.exec(readFileSync(fileAt(address), 'utf8'));
  if (!found) throw new Error(`${address} has no viewBox`);
  return [Number(found[1]), Number(found[2])];
}

export function shotFile(id: string, lang: string): ShotFile {
  const real = [`/shots/${lang}/${id}.webp`, `/shots/${id}.webp`].find((address) => existsSync(fileAt(address)));
  if (real) return { src: real, ...drawnSize(webpSize(fileAt(real))), placeholder: false };
  const stand = `/shots/${id}.placeholder.svg`;
  if (!existsSync(fileAt(stand))) throw new Error(`shot "${id}": no picture and no placeholder ${stand} (see SHOTS.md)`);
  return { src: stand, ...drawnSize(placeholderPixels(stand)), placeholder: true };
}
