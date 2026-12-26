let pending: unknown = null;

export const session = {
  save(snapshot: unknown): void { pending = structuredClone(snapshot); },
  take(): unknown { const s = pending; pending = null; return s; },
  peek(): unknown { return pending; },
  clear(): void { pending = null; },
};
