const WINDOW_MS = 10_000;
let held: { at: number; value: unknown } | null = null;

/** One-level undo that expires, so a stale state can't be restored by accident. */
export function stash(value: unknown): void {
  held = { at: Date.now(), value: structuredClone(value) };
}

export function take(): unknown | null {
  if (!held) return null;
  const fresh = Date.now() - held.at <= WINDOW_MS;
  const v = held.value;
  held = null;
  return fresh ? v : null;
}

export function available(): boolean {
  return !!held && Date.now() - held.at <= WINDOW_MS;
}
