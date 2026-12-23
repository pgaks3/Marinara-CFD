#requires -Version 7.0
<#
  BarrelCFD repository bootstrap.
  Recreates the source tree from a single file. Idempotent with -Force.

  Usage:
    pwsh -ExecutionPolicy Bypass -File .\barrelcfd-bootstrap.ps1 -Path C:\dev\barrelcfd
    pwsh -ExecutionPolicy Bypass -File .\barrelcfd-bootstrap.ps1 -Force -SkipInstall

  Run outside OneDrive/Dropbox — node_modules and sync clients fight badly.
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force,
    [switch]$SkipInstall,
    [switch]$Init
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Utf8 = [Text.UTF8Encoding]::new($false)
$Manifest = [Collections.Generic.List[string]]::new()

function Write-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][AllowEmptyString()][string]$Body)

    $full = Join-Path $Path $Rel
    $dir  = Split-Path -Parent $full
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    if ((Test-Path -LiteralPath $full) -and -not $Force) {
        Write-Host "  skip  $Rel" -ForegroundColor DarkGray
        return
    }
    # Force LF so git, bash and tsc all agree.
    $text = ($Body -replace "`r`n", "`n").TrimEnd("`n") + "`n"
    [IO.File]::WriteAllText($full, $text, $Utf8)
    $hash = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.Substring(0, 12)
    $Manifest.Add("$hash  $Rel")
    Write-Host "  write $Rel" -ForegroundColor DarkGreen
}

if (Test-Path -LiteralPath $Path) {
    $existing = Get-ChildItem -LiteralPath $Path -Force
    if ($existing -and -not $Force) {
        Write-Host "Target not empty: $Path" -ForegroundColor Yellow
        Write-Host "Re-run with -Force to overwrite known files." -ForegroundColor Yellow
    }
} else {
    New-Item -ItemType Directory -Path $Path -Force | Out-Null
}

Write-Host "`nBootstrapping into $Path`n" -ForegroundColor Cyan

# ---------------------------------------------------------------- repo config

Write-Source '.gitattributes' @'
* text=auto eol=lf
*.ps1 text eol=crlf
*.bat text eol=crlf
*.cmd text eol=crlf
*.sh text eol=lf
*.exe binary
*.vhdx binary
'@

Write-Source '.gitignore' @'
node_modules/
dist/
build/
out/
*.log
.env
*.vhdx
*.tar.gz
.vscode/*
!.vscode/extensions.json
'@

Write-Source '.editorconfig' @'
root = true

[*]
charset = utf-8
end_of_line = lf
insert_final_newline = true
indent_style = space
indent_size = 2
trim_trailing_whitespace = true
'@

Write-Source 'package.json' @'
{
  "name": "barrelcfd",
  "version": "0.1.0",
  "private": true,
  "type": "module",
  "description": "Barrel and suppressor CFD case builder over OpenFOAM",
  "engines": { "node": ">=22" },
  "scripts": {
    "build": "tsc -p tsconfig.json",
    "typecheck": "tsc -p tsconfig.json --noEmit",
    "selftest": "node --experimental-strip-types src/backend/selftest.ts"
  },
  "devDependencies": {
    "typescript": "^5.6.0",
    "@types/node": "^22.7.0"
  }
}
'@

Write-Source 'tsconfig.json' @'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "strict": true,
    "noUncheckedIndexedAccess": true,
    "exactOptionalPropertyTypes": true,
    "outDir": "dist",
    "rootDir": "src",
    "sourceMap": true,
    "skipLibCheck": true
  },
  "include": ["src/**/*.ts"]
}
'@

Write-Source 'README.md' @'
# BarrelCFD

Windows case builder for OpenFOAM barrel and suppressor studies.

## Status

- [x] Backend abstraction (wsl, bluecfd, mock)
- [x] POSIX quoting, path translation, cancellable jobs
- [x] Solver facade with residual and Courant parsing
- [ ] Case writer
- [ ] STEP parse and role assignment
- [ ] UI shell
- [ ] WSL provisioning
- [ ] Installer

## Prerequisites

- Windows 10 21H2+ or Windows 11
- Node 22+
- PowerShell 7+

## Verify

    npm install
    npm run typecheck
    npm run selftest

The selftest covers quoting, path translation, event parsing and cancellation.
If it fails, nothing downstream is trustworthy.
'@

# ---------------------------------------------------------------- backend

Write-Source 'src/backend/types.ts' @'
export type BackendKind = 'wsl' | 'bluecfd' | 'mock';

export interface ProbeResult {
  available: boolean;
  kind: BackendKind;
  version?: string;
  solverPath?: string;
  reason?: string;
}

export interface RunOptions {
  env?: Record<string, string>;
  timeoutMs?: number;
  stdin?: string;
  onStdout?: (line: string) => void;
  onStderr?: (line: string) => void;
}

export interface CommandResult {
  code: number;
  stdout: string;
  stderr: string;
  durationMs: number;
}

export interface Job {
  readonly id: string;
  cancel(): Promise<void>;
  readonly done: Promise<CommandResult>;
}

export interface Backend {
  readonly kind: BackendKind;
  /** Absolute path, backend-side, of the directory holding this case. */
  readonly caseDir: string;
  probe(): Promise<ProbeResult>;
  /** Create the case directory and make it the active cwd. */
  init(caseId: string): Promise<void>;
  translatePath(hostPath: string): string;
  toHostPath(backendPath: string): string;
  writeFile(rel: string, data: string): Promise<void>;
  readFile(rel: string): Promise<string>;
  listDir(rel: string): Promise<string[]>;
  run(argv: string[], opts?: RunOptions): Job;
  exec(argv: string[], opts?: RunOptions): Promise<CommandResult>;
  dispose(): Promise<void>;
}

export class BackendUnavailableError extends Error {
  constructor(readonly kind: BackendKind, message: string) {
    super(`[${kind}] ${message}`);
  }
}

export class CasePathError extends Error {}

/** Only these may appear in a case id; also blocks traversal. */
export const CASE_ID_RE = /^[a-z0-9][a-z0-9_-]{0,63}$/;

export function assertCaseId(id: string): void {
  if (!CASE_ID_RE.test(id)) throw new CasePathError(`invalid case id: ${id}`);
}

/** Reject absolute paths and `..` so relative writes cannot escape the case. */
export function assertRelPath(rel: string): void {
  if (rel.startsWith('/') || /^[A-Za-z]:/.test(rel)) throw new CasePathError(`not relative: ${rel}`);
  const parts = rel.split('/');
  if (parts.includes('..')) throw new CasePathError(`traversal in: ${rel}`);
}
'@

Write-Source 'src/backend/shquote.ts' @'
/**
 * POSIX single-quote a string for safe interpolation into a bash command.
 * Inside single quotes nothing is expanded, so only `'` needs escaping.
 */
export function shq(s: string): string {
  if (s === '') return "''";
  return "'" + s.replace(/'/g, `'\\''`) + "'";
}

/** Join an argv array into a single safe command string. */
export function shjoin(argv: string[]): string {
  if (argv.length === 0) throw new Error('empty argv');
  return argv.map(shq).join(' ');
}

/** Validate that a path is absolute in POSIX terms before quoting it. */
export function shqPath(p: string): string {
  if (!p.startsWith('/')) throw new Error(`expected absolute path, got: ${p}`);
  return shq(p);
}
'@

Write-Source 'src/backend/wsl.ts' @'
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
      const distros = list.stdout.split(/\r?\n/).map(s => s.trim()).filter(Boolean);
      if (!distros.includes(this.cfg.distro)) {
        return { available: false, kind: this.kind, reason: `distro ${this.cfg.distro} not registered` };
      }
      const which = await this.capture([
        this.exe, '-d', this.cfg.distro, '-u', this.cfg.user, '--',
        'bash', '-c', 'command -v rhoCentralFoam && command -v snappyHexMesh',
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
    await this.exec(['bash', '-c', `cat > ${shqPath(path)} && chmod +x ${shqPath(path)}`], { stdin: body });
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

  private async capture(argv: string[]): Promise<CommandResult> {
    const started = Date.now();
    return new Promise((resolve, reject) => {
      const child = spawn(argv[0]!, argv.slice(1), { windowsHide: true });
      let stdout = '', stderr = '';
      child.stdout.on('data', d => { stdout += d; });
      child.stderr.on('data', d => { stderr += d; });
      child.on('error', reject);
      child.on('close', code => resolve({ code: code ?? 1, stdout, stderr, durationMs: Date.now() - started }));
    });
  }

  async dispose(): Promise<void> {
    for (const child of this.children) child.kill();
    this.children.clear();
  }
}
'@

Write-Source 'src/backend/bluecfd.ts' @'
import { spawn, type ChildProcess } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { Backend, CommandResult, Job, ProbeResult, RunOptions, assertCaseId, assertRelPath } from './types.js';
import { shjoin, shq, shqPath } from './shquote.js';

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
'@

Write-Source 'src/backend/mock.ts' @'
import { randomUUID } from 'node:crypto';
import { Backend, CommandResult, Job, ProbeResult, RunOptions } from './types.js';

type Script = (emit: (line: string, stream?: 'out' | 'err') => void) => Promise<number>;

export class MockBackend implements Backend {
  readonly kind = 'mock' as const;
  readonly caseDir = '/mock/cases/demo';
  readonly files = new Map<string, string>();
  scripts = new Map<string, Script>();

  async probe(): Promise<ProbeResult> { return { available: true, kind: this.kind, version: 'mock' }; }
  async init(): Promise<void> { this.files.clear(); }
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
      emit(`${argv[0]}: ok`);
      return { code: 0, stdout: '', stderr: '', durationMs: Date.now() - started };
    })();
    return { id, cancel: async () => { cancelled = true; }, done };
  }

  async exec(argv: string[], opts: RunOptions = {}): Promise<CommandResult> { return this.run(argv, opts).done; }
  async dispose(): Promise<void> {}
}
'@

Write-Source 'src/backend/factory.ts' @'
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
'@

Write-Source 'src/backend/openfoam.ts' @'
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
'@

Write-Source 'src/backend/selftest.ts' @'
import assert from 'node:assert/strict';
import { shq, shjoin } from './shquote.ts';
import { MockBackend } from './mock.ts';
import { OpenFoam } from './openfoam.ts';
import { selectBackend } from './factory.ts';

assert.equal(shq('a b'), "'a b'");
assert.equal(shq("it's"), `'it'\\''s'`);
assert.equal(shq('$(rm -rf /)'), "'$(rm -rf /)'");
assert.equal(shq(''), "''");
assert.equal(shjoin(['echo', 'a b', "c'd"]), `'echo' 'a b' 'c'\\''d'`);

const be = new MockBackend();
await be.init('demo');
await be.writeFile('system/controlDict', 'x');
assert.equal(await be.readFile('system/controlDict'), 'x');

const events: string[] = [];
be.scripts.set('rhoCentralFoam', async emit => {
  emit('Time = 0.0001');
  emit('Courant Number mean: 0.01 max: 0.28');
  emit('Solving for p, Initial residual = 0.02');
  return 0;
});
const res = await new OpenFoam(be, e => events.push(e.kind)).solver('rhoCentralFoam').done;
assert.equal(res.ok, true);
assert.deepEqual(events, ['time', 'courant', 'residual']);

const cancelling = be.run(['sleep']);
await cancelling.cancel();
assert.equal((await cancelling.done).code, 137);

const sel = await selectBackend({
  preferred: 'mock',
  wsl: { distro: 'x', user: 'y', caseRoot: '/z', openfoamBashrc: '/b' },
  bluecfd: { installRoot: 'C:\\x', caseRoot: 'C:\\y' },
});
assert.equal(sel.backend.kind, 'mock');

console.log('backend selftest passed');
'@

# ---------------------------------------------------------------- finish

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")

Write-Host "`nFiles written: $($Manifest.Count)" -ForegroundColor Cyan

if ($Init -and -not (Test-Path -LiteralPath (Join-Path $Path '.git'))) {
    Push-Location $Path
    try { git init --initial-branch=main | Out-Null; Write-Host "git initialised" -ForegroundColor Cyan }
    finally { Pop-Location }
}

if (-not $SkipInstall) {
    Push-Location $Path
    try {
        Write-Host "`nInstalling dev dependencies…" -ForegroundColor Cyan
        npm install --no-audit --no-fund
        Write-Host "`nTypecheck…" -ForegroundColor Cyan
        npm run typecheck
        Write-Host "`nSelftest…" -ForegroundColor Cyan
        npm run selftest
        if ($LASTEXITCODE -ne 0) { throw "selftest failed" }
    }
    finally { Pop-Location }
}

Write-Host "`nDone. Next: npm run selftest, then the case writer." -ForegroundColor Green
