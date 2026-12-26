import { Backend, BackendKind, ProbeResult } from './types.js';
import { WslBackend, WslConfig } from './wsl.js';
import { BlueCfdBackend, BlueCfdConfig } from './bluecfd.js';
import { MockBackend } from './mock.js';

export interface BackendConfig {
  preferred: BackendKind;
  wsl: WslConfig;
  bluecfd: BlueCfdConfig;
}

export interface Selection {
  backend: Backend;
  probe: ProbeResult;
  fellBack: boolean;
}

const order = (pref: BackendKind): BackendKind[] =>
  pref === 'mock' ? ['mock'] : [pref, pref === 'wsl' ? 'bluecfd' : 'wsl'];

function construct(kind: BackendKind, cfg: BackendConfig): Backend {
  switch (kind) {
    case 'wsl': return new WslBackend(cfg.wsl);
    case 'bluecfd': return new BlueCfdBackend(cfg.bluecfd);
    case 'mock': return new MockBackend();
  }
}

/** Probe in preference order; return the first that answers. */
export async function selectBackend(cfg: BackendConfig): Promise<Selection> {
  const reasons: string[] = [];
  const kinds = order(cfg.preferred);
  for (let i = 0; i < kinds.length; i++) {
    const backend = construct(kinds[i]!, cfg);
    const probe = await backend.probe();
    if (probe.available) return { backend, probe, fellBack: i > 0 };
    reasons.push(`${kinds[i]}: ${probe.reason ?? 'unavailable'}`);
    await backend.dispose();
  }
  throw new Error(`no usable backend — ${reasons.join('; ')}`);
}
