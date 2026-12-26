import { randomUUID } from 'node:crypto';
import { Backend, CommandResult, Job, ProbeResult, RunOptions } from './types.js';

type Script = (emit: (line: string, stream?: 'out' | 'err') => void) => Promise<number>;

export class MockBackend implements Backend {
  readonly kind = 'mock' as const;
  readonly caseDir = '/mock/cases/demo';
  readonly files = new Map<string, string>();
  scripts = new Map<string, Script>();
  /** Zones the fake solver reports flow for; the caller fills these from the spec. */
  zones: string[] = [];

  async probe(): Promise<ProbeResult> { return { available: true, kind: this.kind, version: 'mock' }; }
  async init(_caseId?: string): Promise<void> { this.files.clear(); }
  translatePath(p: string): string { return p.replace(/\\/g, '/'); }
  toHostPath(p: string): string { return p; }
  async writeFile(rel: string, data: string): Promise<void> { this.files.set(rel, data); }
  async readFile(rel: string): Promise<string> {
    const v = this.files.get(rel);
    if (v === undefined) throw new Error(`no such file: ${rel}`);
    return v;
  }
  async listDir(): Promise<string[]> { return [...this.files.keys()]; }

  run(argv: string[], opts: RunOptions = {}): Job {
    const id = randomUUID().slice(0, 8);
    let cancelled = false;
    const started = Date.now();
    const done = (async (): Promise<CommandResult> => {
      const emit = (line: string, stream: 'out' | 'err' = 'out') => {
        if (stream === 'out') opts.onStdout?.(line); else opts.onStderr?.(line);
      };
      const script = this.scripts.get(argv[0]!);
      if (script) {
        const code = await script(emit);
        return { code: cancelled ? 137 : code, stdout: '', stderr: '', durationMs: Date.now() - started };
      }
      if (argv[0] === 'rhoCentralFoam') {
        emit('Time = 0.0001');
        emit('Courant Number mean: 0.01 max: 0.28');
        this.zones.forEach((z, i) => {
          const factor = i === 0 ? 1.9 : i === this.zones.length - 1 ? 0.4 : 1;
          emit(`surfaceFieldValue ${z}:`);
          emit(`    sum(phi) of phi = ${(1.2e-5 * factor).toExponential(6)}`);
        });
        return { code: cancelled ? 137 : 0, stdout: '', stderr: '', durationMs: Date.now() - started };
      }
      emit(`${argv[0]}: ok`);
      return { code: 0, stdout: '', stderr: '', durationMs: Date.now() - started };
    })();
    return { id, cancel: async () => { cancelled = true; }, done };
  }

  async exec(argv: string[], opts: RunOptions = {}): Promise<CommandResult> { return this.run(argv, opts).done; }
  async dispose(): Promise<void> {}
}