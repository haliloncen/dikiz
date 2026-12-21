// Reads the pixel dimensions of a WebP file from its header bytes. All app screenshots on the site are WebP. The byte
// layout follows RFC 9649.
import { closeSync, openSync, readSync } from 'node:fs';

type Size = [width: number, height: number];

const FOURTEEN_BITS = 2 ** 14;

// Container: "RIFF", file size, "WEBP", then chunks of FourCC + length + payload. The FourCC of the first chunk selects
// the variant (VP8, VP8L or VP8X), and each variant stores the dimensions in a different place.
const sizeIn: Record<string, (chunk: Buffer) => Size | undefined> = {
  // VP8 (lossy): 3-byte frame tag, start code 9d 01 2a, then 16-bit width and height whose low 14 bits are the size
  'VP8 ': (chunk) => (chunk.readUIntBE(3, 3) === 0x9d012a ? [chunk.readUInt16LE(6) % FOURTEEN_BITS, chunk.readUInt16LE(8) % FOURTEEN_BITS] : undefined),
  // VP8L (lossless): signature byte 2f, then width-1 and height-1 as two consecutive 14-bit fields
  VP8L: (chunk) => {
    const packed = chunk.readUInt32LE(1);
    return chunk[0] === 0x2f ? [(packed % FOURTEEN_BITS) + 1, (Math.floor(packed / FOURTEEN_BITS) % FOURTEEN_BITS) + 1] : undefined;
  },
  // VP8X (extended): 4 bytes of flags, then canvas width-1 and height-1 as 24-bit little-endian values
  VP8X: (chunk) => [chunk.readUIntLE(4, 3) + 1, chunk.readUIntLE(7, 3) + 1],
};

export function webpSize(file: string): Size {
  const head = Buffer.alloc(32);
  const handle = openSync(file, 'r');
  try { readSync(handle, head, 0, head.length, 0); } finally { closeSync(handle); }
  const text = head.toString('latin1');
  const size = text.startsWith('RIFF') && text.startsWith('WEBP', 8) ? sizeIn[text.slice(12, 16)]?.(head.subarray(20)) : undefined;
  if (!size) throw new Error(`${file} is not a WebP picture, or a damaged one: its size cannot be read`);
  return size;
}
