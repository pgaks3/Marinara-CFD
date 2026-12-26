import { selectBackend } from './factory.js';
import type { Backend } from './types.js';
import type { WslConfig } from './wsl.js';

export interface CreateOptions {
  wsl: WslConfig;
  allowMock?: boolean;
}

export interface Selected {
  backend: Backend;
  usedMock: boolean;
}

/**
 * Prefer WSL; fall back to the mock only when development allows it, so a
 * packaged build never silently simulates.
 */
export async function createBackend(opts: CreateOptions): Promise<Selected> {
  try {
    const sel = await selectBackend({
      preferred: 'wsl',
      wsl: opts.wsl,
      bluecfd: { installRoot: 'C:\\blueCFD-Core-2020', caseRoot: 'C:\\cases' },
    });
    return { backend: sel.backend, usedMock: sel.backend.kind === 'mock' };
  } catch (e) {
    if (!opts.allowMock) throw e;
    const sel = await selectBackend({
      preferred: 'mock',
      wsl: opts.wsl,
      bluecfd: { installRoot: 'C:\\blueCFD-Core-2020', caseRoot: 'C:\\cases' },
    });
    return { backend: sel.backend, usedMock: true };
  }
}
