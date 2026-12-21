/** Synthetic TypeScript types. */
interface User {
  id: number;
  name?: string;
  readonly tags: string[];
}

type Result<T> = { ok: true; value: T } | { ok: false; error: string };

export function greet(user: User): Result<string> {
  if (!user.name) return { ok: false, error: 'no name' };
  return { ok: true, value: `Hello ${user.name}` };
}
