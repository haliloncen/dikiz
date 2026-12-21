// Small synthetic JavaScript module.
import { readFile } from 'node:fs/promises';

const LIMIT = 10;
const pattern = /^[a-z]+\d{2,}$/i;

export async function load(path) {
  const text = await readFile(path, 'utf8');
  const lines = text.split('\n').filter((l) => pattern.test(l));
  return lines.slice(0, LIMIT).map((l, i) => `${i + 1}: ${l}`);
}

class Counter {
  #count = 0;
  increment() { this.#count += 1; return this.#count; }
}
