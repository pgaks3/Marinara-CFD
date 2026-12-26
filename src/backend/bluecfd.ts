import { spawn, type ChildProcess } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { Backend, CommandResult, Job, ProbeResult, RunOptions, assertCaseId, assertRelPath } from './types.js';
import { shjoin, shqPath } from './shquote.js';

export interface BlueCfdConfig {
  installRoot: string;
  caseRoot: string;
}

/** Native MSYS2 backend for machines where WSL is blocked. */
export class BlueCfdBackend implements Backend {
  readonly kind = 'bluecfd' as const;
  private caseDirValue = '';
  private children = new Set<ChildProcess>();

  constructor(private readonly cfg: BlueCfdConfig) {}

  get caseDir(): string { return this.caseDirValue; }

  private get bash(): string {
    return `${this.cfg.installRoot}\\msys64\\usr\\bin\\bash.exe`;
  }

  async probe(): Promise<ProbeResult> {
    try {
      const r = await this.capture([this.bash, '-lc', 'command -v rhoCentralFoam']);
      if (r.code !== 0) return { available: false, kind: this.kind, reason: 'OpenFOAM not found in blueCFD install' };
      return { available: true, kind: this.kind, solverPath: r.stdout.trim() };
    } catch (err) {
      return { available: false, kind: this.kind, reason: (err as Error).message };
    }
  }

  async init(caseId: string): Promise<void> {
    assertCaseId(caseId);
    this.caseDirValue = `${this.cfg.caseRoot}\\${caseId}`;
    await this.exec(['mkdir', '-p', this.translatePath(this.caseDirValue)]);
  }

  translatePath(hostPath: string): string {
    const m = /^([A-Za-z]):[\\/](.*)$/.exec(hostPath);
    if (!m) throw new Error(`not a Windows absolute path: ${hostPath}`);
    return `/${m[1]!.toLowerCase()}/${m[2]!.replace(/\\/g, '/')}`;
  }

  toHostPath(backendPath: string): string {
    const m = /^\/([a-z])\/(.*)$/.exec(backendPath);
    return m ? `${m[1]!.toUpperCase()}:\\${m[2]!.replace(/\//g, '\\')}` : backendPath;
  }

  private abs(rel: string): string {
    assertRelPath(rel);
    return `${this.translatePath(this.caseDirValue)}/${rel}`;
  }

  async writeFile(rel: string, data: string): Promise<void> {
    const target = this.abs(rel);
    await this.exec(['mkdir', '-p', target.slice(0, target.lastIndexOf('/'))]);
    const r = await this.exec(['bash', '-c', `cat > ${shqPath(target)}`], { stdin: data });
    if (r.code !== 0) throw new Error(`write ${rel} failed: ${r.stderr}`);
  }

  async readFile(rel: string): Promise<string> {
    const r = await this.exec(['cat', this.abs(rel)]);
    if (r.code !== 0) throw new Error(`read ${rel} failed: ${r.stderr}`);
    return r.stdout;
  }

  async listDir(rel = ''): Promise<string[]> {
    const r = await this.exec(['ls', '-1', rel ? this.abs(rel) : this.translatePath(this.caseDirValue)]);
    return r.code === 0 ? r.stdout.split(/\r?\n/).filter(Boolean) : [];
  }

  run(argv: string[], opts: RunOptions = {}): Job {
    const id = randomUUID().slice(0, 8);
    let child: ChildProcess | undefined;
    let cancelled = false;
    const started = Date.now();
    let stdout = '', stderr = '';
    const env = { ...(opts.env ?? {}), BARRELCFD_JOB: id };

    const done = (async () => {
      const cmd = `cd ${shqPath(this.translatePath(this.caseDirValue))} && exec ${shjoin(argv)}`;
      return new Promise<CommandResult>((resolve, reject) => {
        child = spawn(this.bash, ['-lc', cmd], {
          windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'], env: { ...process.env, ...env },
        });
        this.children.add(child);
        child.stdin?.end(opts.stdin ?? '');
        child.stdout!.setEncoding('utf8');
        child.stderr!.setEncoding('utf8');
        let outAcc = '', errAcc = '';
        child.stdout!.on('data', (c: string) => {
          outAcc += c; const ls = outAcc.split(/\r?\n/); outAcc = ls.pop() ?? '';
          for (const l of ls) { stdout += l + '\n'; opts.onStdout?.(l); }
        });
        child.stderr!.on('data', (c: string) => {
          errAcc += c; const ls = errAcc.split(/\r?\n/); errAcc = ls.pop() ?? '';
          for (const l of ls) { stderr += l + '\n'; opts.onStderr?.(l); }
        });
        child.on('error', reject);
        child.on('close', code => {
          this.children.delete(child!);
          resolve({ code: cancelled ? 137 : (code ?? 1), stdout, stderr, durationMs: Date.now() - started });
        });
      });
    })();

    return { id, cancel: async () => { cancelled = true; child?.kill(); }, done };
  }

  async exec(argv: string[], opts: RunOptions = {}): Promise<CommandResult> { return this.run(argv, opts).done; }

  private async capture(argv: string[]): Promise<CommandResult> {
    const started = Date.now();
    return new Promise((resolve, reject) => {
      const c = spawn(argv[0]!, argv.slice(1), { windowsHide: true });
      let o = '', e = '';
      c.stdout.on('data', d => { o += d; });
      c.stderr.on('data', d => { e += d; });
      c.on('error', reject);
      c.on('close', code => resolve({ code: code ?? 1, stdout: o, stderr: e, durationMs: Date.now() - started }));
    });
  }

  async dispose(): Promise<void> { for (const c of this.children) c.kill(); this.children.clear(); }
}
