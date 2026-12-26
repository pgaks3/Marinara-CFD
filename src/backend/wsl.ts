import { spawn, type ChildProcess } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import {
  Backend, BackendUnavailableError, CommandResult, Job, ProbeResult,
  RunOptions, assertCaseId, assertRelPath,
} from './types.js';
import { shjoin, shq, shqPath } from './shquote.js';

export interface WslConfig {
  distro: string;
  user: string;
  caseRoot: string;
  openfoamBashrc: string;
  wslExe?: string;
}

const LINE_LIMIT = 1 << 16;

export class WslBackend implements Backend {
  readonly kind = 'wsl' as const;
  private caseDirValue = '';
  private children = new Set<ChildProcess>();
  private tmpCounter = 0;

  constructor(private readonly cfg: WslConfig) {}

  get caseDir(): string { return this.caseDirValue; }

  private get exe(): string { return this.cfg.wslExe ?? 'wsl.exe'; }

  async probe(): Promise<ProbeResult> {
    try {
      const list = await this.capture([this.exe, '-l', '-q']);
      const distros = list.stdout.replace(/\u0000/g, '').split(/\r?\n/).map(s => s.trim()).filter(Boolean);
      if (!distros.includes(this.cfg.distro)) {
        return { available: false, kind: this.kind, reason: `distro ${this.cfg.distro} not registered` };
      }
      // Non-interactive bash skips ~/.bashrc, so the environment is sourced here.
      const which = await this.capture([
        this.exe, '-d', this.cfg.distro, '-u', this.cfg.user, '--',
        'bash', '-c', `source ${this.cfg.openfoamBashrc} >/dev/null 2>&1 && command -v rhoCentralFoam && command -v snappyHexMesh`,
      ]);
      if (which.code !== 0) {
        return { available: false, kind: this.kind, reason: 'OpenFOAM not on PATH in distro' };
      }
      return {
        available: true, kind: this.kind,
        solverPath: which.stdout.split(/\r?\n/)[0]?.trim(),
        version: this.cfg.openfoamBashrc,
      };
    } catch (err) {
      return { available: false, kind: this.kind, reason: (err as Error).message };
    }
  }

  async init(caseId: string): Promise<void> {
    assertCaseId(caseId);
    this.caseDirValue = `${this.cfg.caseRoot}/${caseId}`;
    const r = await this.exec(['mkdir', '-p', this.caseDirValue]);
    if (r.code !== 0) throw new BackendUnavailableError(this.kind, `mkdir failed: ${r.stderr}`);
  }

  translatePath(hostPath: string): string {
    // Paths handed back by toHostPath are UNC; map those before drive letters.
    const unc = /^\\\\wsl\$\\[^\\]+\\(.*)$/.exec(hostPath);
    if (unc) return '/' + unc[1]!.replace(/\\/g, '/');
    const m = /^([A-Za-z]):[\\/](.*)$/.exec(hostPath);
    if (!m) throw new Error(`not a Windows absolute path: ${hostPath}`);
    return `/mnt/${m[1]!.toLowerCase()}/${m[2]!.replace(/\\/g, '/')}`;
  }

  toHostPath(backendPath: string): string {
    const m = /^\/mnt\/([a-z])\/(.*)$/.exec(backendPath);
    if (m) return `${m[1]!.toUpperCase()}:\\${m[2]!.replace(/\//g, '\\')}`;
    return `\\\\wsl$\\${this.cfg.distro}${backendPath.replace(/\//g, '\\')}`;
  }

  private abs(rel: string): string {
    assertRelPath(rel);
    return `${this.caseDirValue}/${rel}`;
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
    const r = await this.exec(['ls', '-1', rel ? this.abs(rel) : this.caseDirValue]);
    return r.code === 0 ? r.stdout.split(/\r?\n/).filter(Boolean) : [];
  }

  /**
   * Sourcing the OpenFOAM bashrc here (not relying on ~/.bashrc, which
   * non-interactive bash skips) gives the solver a valid environment, and the
   * unique script name gives cancellation a reliable pkill handle.
   */
  private async wrapper(jobId: string, argv: string[], env: Record<string, string>): Promise<string> {
    const path = `/tmp/barrelcfd-${jobId}-${this.tmpCounter++}.sh`;
    const envLines = Object.entries({ ...env, BARRELCFD_JOB: jobId })
      .map(([k, v]) => `export ${k}=${shq(v)}`).join('\n');
    const body = [
      '#!/bin/bash',
      `source ${shqPath(this.cfg.openfoamBashrc)} >/dev/null 2>&1 || true`,
      envLines,
      `cd ${shqPath(this.caseDirValue)}`,
      `exec ${shjoin(argv)}`,
    ].join('\n');
    // exec() would call run(), which needs a wrapper: recursion. capture() does not.
    const staged = await this.capture(
      [this.exe, '-d', this.cfg.distro, '-u', this.cfg.user, '--',
        'bash', '-c', `cat > ${shqPath(path)} && chmod +x ${shqPath(path)}`],
      body,
    );
    if (staged.code !== 0) {
      throw new BackendUnavailableError(this.kind, `could not stage the job script: ${staged.stderr}`);
    }
    return path;
  }

  run(argv: string[], opts: RunOptions = {}): Job {
    const id = randomUUID().slice(0, 8);
    let child: ChildProcess | undefined;
    let cancelled = false;
    const started = Date.now();
    let stdout = '';
    let stderr = '';
    let killTimer: NodeJS.Timeout | undefined;

    const done = (async (): Promise<CommandResult> => {
      const script = await this.wrapper(id, argv, opts.env ?? {});
      return new Promise<CommandResult>((resolve, reject) => {
        child = spawn(this.exe, ['-d', this.cfg.distro, '-u', this.cfg.user, '--', 'bash', script], {
          windowsHide: true,
          stdio: ['pipe', 'pipe', 'pipe'],
        });
        this.children.add(child);
        child.stdin?.end(opts.stdin ?? '');

        const pump = (stream: NodeJS.ReadableStream, sink: (l: string) => void, which: 'out' | 'err') => {
          let acc = '';
          stream.setEncoding('utf8');
          stream.on('data', (chunk: string) => {
            acc += chunk;
            const lines = acc.split(/\r?\n/);
            acc = lines.pop() ?? '';
            if (acc.length > LINE_LIMIT) { lines.push(acc); acc = ''; }
            for (const line of lines) {
              if (which === 'out') stdout += line + '\n'; else stderr += line + '\n';
              sink(line);
            }
          });
        };
        pump(child.stdout!, opts.onStdout ?? (() => {}), 'out');
        pump(child.stderr!, opts.onStderr ?? (() => {}), 'err');

        if (opts.timeoutMs) {
          killTimer = setTimeout(() => { void this.cancelScript(id, child); }, opts.timeoutMs);
        }

        child.on('error', reject);
        child.on('close', (code, signal) => {
          this.children.delete(child!);
          if (killTimer) clearTimeout(killTimer);
          // wsl.exe reports 0 even when the Linux side is killed; trust our flag.
          const effective = cancelled ? 137 : (code ?? (signal ? 137 : 1));
          resolve({ code: effective, stdout, stderr, durationMs: Date.now() - started });
        });
      });
    })();

    return {
      id,
      cancel: async () => { cancelled = true; await this.cancelScript(id, child); },
      done,
    };
  }

  private async cancelScript(jobId: string, child?: ChildProcess): Promise<void> {
    child?.kill();
    await this.capture([
      this.exe, '-d', this.cfg.distro, '-u', this.cfg.user, '--',
      'bash', '-c', `pkill -TERM -f ${shq(`barrelcfd-${jobId}`)} || true`,
    ]);
  }

  async exec(argv: string[], opts: RunOptions = {}): Promise<CommandResult> {
    return this.run(argv, opts).done;
  }

  private async capture(argv: string[], stdin?: string): Promise<CommandResult> {
    const started = Date.now();
    return new Promise((resolve, reject) => {
      const child = spawn(argv[0]!, argv.slice(1), { windowsHide: true });
      let stdout = '', stderr = '';
      child.stdout.on('data', d => { stdout += d; });
      child.stderr.on('data', d => { stderr += d; });
      child.on('error', reject);
      child.on('close', code => resolve({ code: code ?? 1, stdout, stderr, durationMs: Date.now() - started }));
      child.stdin.end(stdin ?? '');
    });
  }

  async dispose(): Promise<void> {
    for (const child of this.children) child.kill();
    this.children.clear();
  }
}
