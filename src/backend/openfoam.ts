import { Backend } from './types.js';

export interface SolverEvent {
  kind: 'time' | 'courant' | 'residual' | 'log';
  time?: number;
  value?: number;
  field?: string;
  line: string;
}

export interface RunHandle {
  cancel(): Promise<void>;
  done: Promise<{ ok: boolean; exitCode: number; durationMs: number }>;
}

const RE_TIME = /^Time = ([0-9.eE+-]+)s?$/;
const RE_COURANT = /^Courant Number mean: [^ ]+ max: ([0-9.eE+-]+)/;
const RE_RESIDUAL = /^Solving for (\w+), Initial residual = ([0-9.eE+-]+)/;

export class OpenFoam {
  constructor(private readonly backend: Backend, private readonly onEvent: (e: SolverEvent) => void) {}

  private async stage(files: Record<string, string>): Promise<void> {
    for (const [rel, body] of Object.entries(files)) await this.backend.writeFile(rel, body);
  }

  async mesh(files: Record<string, string>): Promise<RunHandle> {
    await this.stage(files);
    const check = await this.backend.exec(['checkMesh', '-allGeometry', '-allTopology']);
    this.onEvent({ kind: 'log', line: `checkMesh exit ${check.code}` });
    if (check.code !== 0) {
      return { cancel: async () => {}, done: Promise.resolve({ ok: false, exitCode: check.code, durationMs: check.durationMs }) };
    }
    return this.solver('rhoCentralFoam', ['-parallel']);
  }

  solver(binary: string, args: string[] = []): RunHandle {
    const job = this.backend.run([binary, ...args], {
      onStdout: line => {
        const t = RE_TIME.exec(line);
        if (t) return this.onEvent({ kind: 'time', time: Number(t[1]), line });
        const co = RE_COURANT.exec(line);
        if (co) return this.onEvent({ kind: 'courant', value: Number(co[1]), line });
        const r = RE_RESIDUAL.exec(line);
        if (r) return this.onEvent({ kind: 'residual', field: r[1], value: Number(r[2]), line });
        this.onEvent({ kind: 'log', line });
      },
      onStderr: line => this.onEvent({ kind: 'log', line }),
    });
    return {
      cancel: () => job.cancel(),
      done: job.done.then(r => ({ ok: r.code === 0, exitCode: r.code, durationMs: r.durationMs })),
    };
  }
}
