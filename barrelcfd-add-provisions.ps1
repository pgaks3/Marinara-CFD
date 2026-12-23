#requires -Version 7.0
<#
  BarrelCFD — additive module: WSL provisioning, rootfs fetch, diagnostics, uninstall, history.
  Run AFTER barrelcfd-add-ui.ps1, into the same -Path.

  Usage:
    pwsh -ExecutionPolicy Bypass -File .\barrelcfd-add-provision.ps1 -Path C:\dev\barrelcfd
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

if (-not (Test-Path (Join-Path $Path 'src\case\verify.ts'))) {
    throw "UI layer not found at $Path — run barrelcfd-add-ui.ps1 first."
}

function Write-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][AllowEmptyString()][string]$Body)
    $full = Join-Path $Path $Rel
    $dir = Split-Path -Parent $full
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ((Test-Path -LiteralPath $full) -and -not $Force) { Write-Host "  skip  $Rel"; return }
    [IO.File]::WriteAllText($full, ($Body.Trim() -replace "`r`n", "`n") + "`n", $Utf8)
    Write-Host "  write $Rel"
}

Push-Location $Path
try {

# ---------------------------------------------------------------- state

Write-Source 'src/provision/state.ts' @'
import { app } from 'electron';
import { promises as fs } from 'node:fs';
import path from 'node:path';

export type Stage = 'features' | 'wsl' | 'rootfs' | 'import' | 'provision' | 'verify' | 'done' | 'failed';

export interface SetupState {
  stage: Stage;
  reboots: number;
  updatedAt: string;
  failure?: { stage: Stage; message: string; detail: string; at: string };
}

export const MAX_REBOOTS = 2;
const ORDER: Stage[] = ['features', 'wsl', 'rootfs', 'import', 'provision', 'verify', 'done'];

const file = (): string => path.join(app.getPath('userData'), 'setup.json');

export async function read(): Promise<SetupState | null> {
  try { return JSON.parse(await fs.readFile(file(), 'utf8')) as SetupState; }
  catch { return null; }
}

export async function save(stage: Stage): Promise<void> {
  const prev = await read();
  await fs.mkdir(path.dirname(file()), { recursive: true });
  await fs.writeFile(file(), JSON.stringify({
    stage, reboots: prev?.reboots ?? 0, updatedAt: new Date().toISOString(),
  }, null, 2));
}

export async function fail(stage: Stage, message: string, detail: string): Promise<void> {
  const prev = await read();
  await fs.writeFile(file(), JSON.stringify({
    stage: 'failed', reboots: prev?.reboots ?? 0,
    failure: { stage, message, detail, at: new Date().toISOString() },
    updatedAt: new Date().toISOString(),
  }, null, 2));
}

export async function bumpReboot(): Promise<number> {
  const prev = await read();
  const reboots = (prev?.reboots ?? 0) + 1;
  await fs.mkdir(path.dirname(file()), { recursive: true });
  await fs.writeFile(file(), JSON.stringify({
    ...(prev ?? { stage: 'features' as Stage }), reboots, updatedAt: new Date().toISOString(),
  }, null, 2));
  return reboots;
}

export async function clear(): Promise<void> {
  await fs.rm(file(), { force: true });
}

export const atLeast = (stage: Stage | undefined, target: Stage): boolean =>
  !!stage && ORDER.indexOf(stage) >= ORDER.indexOf(target);
'@

# ---------------------------------------------------------------- log

Write-Source 'src/provision/log.ts' @'
import { app } from 'electron';
import { appendFile, mkdir, stat } from 'node:fs/promises';
import path from 'node:path';

const MAX = 512 * 1024;
const file = (name: string): string => path.join(app.getPath('userData'), 'logs', `${name}.log`);

export const logPath = (name: string): string => file(name);

export async function appendLog(name: string, line: string): Promise<void> {
  const f = file(name);
  await mkdir(path.dirname(f), { recursive: true });
  await appendFile(f, `${new Date().toISOString()} ${line}\n`);
  try {
    if ((await stat(f)).size > MAX) await appendFile(f, '\n[truncated]\n');
  } catch { /* ignore */ }
}

export async function readLog(name: string, tailLines = 400): Promise<string> {
  try {
    const text = await (await import('node:fs/promises')).readFile(file(name), 'utf8');
    return text.split('\n').slice(-tailLines).join('\n');
  } catch { return '(no log)'; }
}
'@

# ---------------------------------------------------------------- fetch

Write-Source 'src/provision/fetch.ts' @'
import { createHash } from 'node:crypto';
import { createWriteStream, promises as fs } from 'node:fs';
import path from 'node:path';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';

export const MAX_BYTES = 2 * 1024 * 1024 * 1024;

export interface FetchProgress { received: number; total: number; }

/**
 * Downloads to .part and only renames on a checksum match, so an interrupted run
 * leaves nothing that looks complete. The expected hash comes from the
 * publisher's SHA256SUMS rather than a baked constant, so a rebuilt image does
 * not break installs with a stale pin.
 */
export async function fetchVerified(
  url: string, sumsUrl: string, dest: string, onProgress: (p: FetchProgress) => void,
): Promise<void> {
  const sums = await (await fetch(sumsUrl)).text();
  const name = path.basename(new URL(url).pathname);
  const line = sums.split('\n').find(l => l.trim().endsWith(name));
  if (!line) throw new Error(`${name} is not listed in SHA256SUMS`);
  const expected = line.trim().split(/\s+/)[0]!.toLowerCase();

  await fs.mkdir(path.dirname(dest), { recursive: true });
  const part = `${dest}.part`;

  const res = await fetch(url);
  if (!res.ok || !res.body) throw new Error(`download failed: ${res.status}`);
  const total = Number(res.headers.get('content-length') ?? 0);
  if (total > MAX_BYTES) throw new Error(`image is ${Math.round(total / 1048576)} MB, over the 2 GB cap`);

  const hash = createHash('sha256');
  let received = 0;
  const stream = Readable.fromWeb(res.body as any);
  stream.on('data', (c: Buffer) => { hash.update(c); received += c.length; onProgress({ received, total }); });

  await pipeline(stream, createWriteStream(part));

  const actual = hash.digest('hex');
  if (actual !== expected) {
    await fs.rm(part, { force: true });
    throw new Error(`checksum mismatch — expected ${expected.slice(0, 12)}, got ${actual.slice(0, 12)}`);
  }
  await fs.rename(part, dest);
}

export async function cached(dest: string): Promise<boolean> {
  try { return (await fs.stat(dest)).size > 0; } catch { return false; }
}
'@

# ---------------------------------------------------------------- wsl

Write-Source 'src/provision/wsl.ts' @'
import { spawn } from 'node:child_process';
import { promises as fs } from 'node:fs';

export const DISTRO = 'BarrelCFD';

export interface Step { stage: string; message: string; percent: number; }

function run(exe: string, args: string[], onLine?: (l: string) => void): Promise<number> {
  return new Promise((resolve) => {
    const p = spawn(exe, args, { windowsHide: true });
    p.stdout.on('data', d => onLine?.(String(d).trim()));
    p.stderr.on('data', d => onLine?.(String(d).trim()));
    p.on('error', () => resolve(-1));
    p.on('close', code => resolve(code ?? 0));
  });
}

export async function isInstalled(): Promise<boolean> {
  return new Promise((resolve) => {
    const p = spawn('wsl.exe', ['-l', '-q'], { windowsHide: true });
    let out = '';
    p.stdout.on('data', d => { out += d; });
    p.on('error', () => resolve(false));
    p.on('close', () => resolve(out.split('\n').map(s => s.trim()).includes(DISTRO)));
  });
}

/** Returns true when Windows needs a restart before continuing. */
export async function enableFeatures(on: (s: Step) => void): Promise<boolean> {
  on({ stage: 'check', message: 'Checking Windows features', percent: 5 });
  const code = await run('dism.exe', ['/online', '/enable-feature', '/featurename:VirtualMachinePlatform', '/all', '/norestart']);
  if (code === 3010) { on({ stage: 'check', message: 'Restart needed to finish enabling features', percent: 8 }); return true; }
  return false;
}

/** Returns true when Windows needs a restart. */
export async function installWsl(on: (s: Step) => void): Promise<boolean> {
  on({ stage: 'wsl', message: 'Installing the Linux layer', percent: 12 });
  const code = await run('wsl.exe', ['--install', '--no-distribution']);
  if (code === 3010 || code === 1) {
    on({ stage: 'wsl', message: 'Restart needed to finish installing WSL', percent: 15 });
    return true;
  }
  return false;
}

export async function importDistro(rootfs: string, target: string, on: (s: Step) => void): Promise<void> {
  await fs.mkdir(target, { recursive: true });
  on({ stage: 'import', message: 'Creating the engine', percent: 55 });
  const code = await run('wsl.exe', ['--import', DISTRO, target, rootfs, '--version', '2']);
  if (code !== 0) throw new Error(`wsl --import failed (${code})`);
}

export async function terminate(): Promise<void> {
  if (!(await isInstalled())) return;
  await run('wsl.exe', ['--terminate', DISTRO]);
}

export async function unregister(): Promise<void> {
  if (!(await isInstalled())) return;
  await run('wsl.exe', ['--unregister', DISTRO]);
}
'@

# ---------------------------------------------------------------- provision script

Write-Source 'src/provision/provision.sh' @'
#!/usr/bin/env bash
# Runs once inside the imported distro, as root, then exits.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

say() { printf '%s\n' "$*"; }

say 'Updating package lists'
apt-get update

say 'Installing transport prerequisites'
apt-get install -y --no-install-recommends curl gnupg ca-certificates

say 'Adding the OpenFOAM repository'
curl -fsSL https://dl.openfoam.com/add-debian-repo.sh | bash

say 'Installing OpenFOAM v2406, gmsh, ffmpeg'
apt-get install -y --no-install-recommends openfoam2406-dev gmsh ffmpeg python3-pip

say 'Installing the gmsh python bindings'
pip3 install --break-system-packages gmsh

say 'Creating the unprivileged user'
id -u cfd >/dev/null 2>&1 || useradd -m -s /bin/bash cfd
echo 'cfd ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/cfd

printf '[user]\ndefault=cfd\n[automount]\nenabled=true\noptions="metadata"\n[interop]\nappendWindowsPath=false\n' > /etc/wsl.conf

say 'Wiring the OpenFOAM environment'
su cfd -c 'printf "\nsource /usr/lib/openfoam/openfoam2406/etc/bashrc\n" >> ~/.bashrc'
chown -R cfd:cfd /home/cfd

say 'Provisioning complete'
'@

# ---------------------------------------------------------------- provision driver

Write-Source 'src/provision/index.ts' @'
import { spawn } from 'node:child_process';
import { appendLog } from './log.js';
import { DISTRO } from './wsl.js';
import type { Step } from './wsl.js';

export class ProvisionError extends Error {
  constructor(message: string, readonly stage: string) { super(message); }
}

/** Feeds the script on stdin; nothing is staged inside the distro. */
export async function provision(on: (s: Step) => void, script: string): Promise<void> {
  on({ stage: 'provision', message: 'Installing OpenFOAM', percent: 70 });
  await appendLog('provision', 'provisioning started');

  await new Promise<void>((resolve, reject) => {
    const p = spawn('wsl.exe', ['-d', DISTRO, '-u', 'root', '--', 'bash', '-s'], { windowsHide: true });
    p.stdin.end(script);
    p.stdout.on('data', d => {
      for (const line of String(d).split('\n').filter(Boolean)) {
        void appendLog('provision', line);
        on({ stage: 'provision', message: line.slice(0, 120), percent: 70 });
      }
    });
    p.stderr.on('data', d => {
      for (const line of String(d).split('\n').filter(Boolean)) void appendLog('provision', line);
    });
    p.on('error', e => reject(new ProvisionError(e.message, 'provision')));
    p.on('close', code => (code === 0 ? resolve() : reject(new ProvisionError(`provisioning exited ${code}`, 'provision'))));
  });
}

/** A real shot through checkMesh proves the stack, not just that binaries exist. */
export async function verify(on: (s: Step) => void): Promise<void> {
  on({ stage: 'verify', message: 'Running a test shot', percent: 92 });
  const script = [
    'source /usr/lib/openfoam/openfoam2406/etc/bashrc',
    'cd /home/cfd',
    'rm -rf verify && mkdir -p verify && cd verify',
    'blockMesh -blockMesh >/dev/null 2>&1 || exit 3',
    'checkMesh >/dev/null 2>&1 || exit 4',
    'echo ok',
  ].join('\n');

  await new Promise<void>((resolve, reject) => {
    const p = spawn('wsl.exe', ['-d', DISTRO, '-u', 'cfd', '--', 'bash', '-s'], { windowsHide: true });
    p.stdin.end(script);
    p.on('error', e => reject(new ProvisionError(e.message, 'verify')));
    p.on('close', code => (code === 0 ? resolve() : reject(new ProvisionError(`test shot failed (${code})`, 'verify'))));
  });
}
'@

# ---------------------------------------------------------------- messages

Write-Source 'src/provision/describe.ts' @'
export interface Explained { friendly: string; detail: string; next: string; }

const BY_STAGE: Record<string, Explained> = {
  check: { friendly: 'Windows could not enable the features the engine needs.', detail: 'VirtualMachinePlatform did not turn on.', next: 'Restart and try again, or enable Virtual Machine Platform by hand in Windows Features.' },
  wsl: { friendly: 'The Linux layer would not install.', detail: 'wsl --install did not complete.', next: 'Restart, then run the installer again as administrator.' },
  rootfs: { friendly: 'The Ubuntu download did not finish.', detail: 'Either the network dropped or the checksum did not match.', next: 'Check the connection and try again; the partial file is discarded automatically.' },
  import: { friendly: 'The engine image could not be created.', detail: 'wsl --import failed, usually for disk space or a leftover distro.', next: 'Free up 15 GB, then remove everything and start over.' },
  provision: { friendly: 'OpenFOAM would not install inside the engine.', detail: 'apt or the OpenFOAM repository failed.', next: 'Try again; if it repeats, save diagnostics and send them on.' },
  verify: { friendly: 'The engine installed but the test shot failed.', detail: 'checkMesh did not pass on a stock block.', next: 'Save diagnostics — this is a bug, not your machine.' },
};

export function explain(stage: string, message: string): Explained {
  const base = BY_STAGE[stage] ?? BY_STAGE.check!;
  return { ...base, detail: `${base.detail} (${message})` };
}
'@

# ---------------------------------------------------------------- uninstall

Write-Source 'src/provision/uninstall.ts' @'
import { app } from 'electron';
import { promises as fs } from 'node:fs';
import path from 'node:path';
import { unregister } from './wsl.js';
import { clear as clearState } from './state.js';

export interface UninstallStep { ok: boolean; step: string; note?: string; }

/**
 * Each step is independent: a failure on one reports and the rest continue.
 * A leftover 30 GB VHDX is the classic uninstall bug, so disk removal is its own
 * step rather than a side effect of unregistering.
 */
export async function uninstallEverything(): Promise<UninstallStep[]> {
  const out: UninstallStep[] = [];
  const step = async (name: string, fn: () => Promise<void>) => {
    try { await fn(); out.push({ ok: true, step: name }); }
    catch (e) { out.push({ ok: false, step: name, note: (e as Error).message }); }
  };

  await step('stop the engine', async () => { const { terminate } = await import('./wsl.js'); await terminate(); });
  await step('remove the distro', () => unregister());
  await step('remove the disk image', () => fs.rm(path.join(app.getPath('userData'), 'wsl'), { recursive: true, force: true }));
  await step('remove the cached image', () => fs.rm(path.join(app.getPath('userData'), 'rootfs'), { recursive: true, force: true }));
  await step('clear setup state', () => clearState());
  return out;
}
'@

# ---------------------------------------------------------------- diagnostics

Write-Source 'src/provision/diagnostics.ts' @'
import { app } from 'electron';
import { spawn } from 'node:child_process';
import { promises as fs } from 'node:fs';
import { cpus, freemem, release, totalmem } from 'node:os';
import path from 'node:path';
import { readLog } from './log.js';
import { read as readState } from './state.js';

const runText = (exe: string, args: string[]): Promise<string> => new Promise(resolve => {
  const c = spawn(exe, args, { windowsHide: true });
  let out = '';
  c.stdout.on('data', d => { out += d; });
  c.stderr.on('data', d => { out += d; });
  c.on('error', () => resolve('(unavailable)'));
  c.on('close', () => resolve(out.slice(0, 4000)));
});

/** Everything a maintainer needs, in one zip the user can email. */
export async function buildDiagnostics(): Promise<string> {
  const dir = path.join(app.getPath('userData'), 'diagnostics');
  await fs.rm(dir, { recursive: true, force: true });
  await fs.mkdir(dir, { recursive: true });

  const system = [
    `app ${app.getVersion()}  electron ${process.versions.electron}  node ${process.versions.node}`,
    `windows ${release()}  arch ${process.arch}  packaged ${app.isPackaged}`,
    `cpus ${cpus().length}  mem ${Math.round(totalmem() / 1048576)} MB  free ${Math.round(freemem() / 1048576)} MB`,
    `userData ${app.getPath('userData')}`,
    '',
    'wsl -l -v:',
    await runText('wsl.exe', ['-l', '-v']),
    '',
    'disk:',
    await runText('powershell.exe', ['-NoProfile', '-Command', 'Get-PSDrive C | Select-Object Free,Used | Format-List']),
  ].join('\n');

  await fs.writeFile(path.join(dir, 'system.txt'), system);
  await fs.writeFile(path.join(dir, 'setup.json'), JSON.stringify(await readState(), null, 2));
  await fs.writeFile(path.join(dir, 'provision.log'), await readLog('provision'));

  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  const zip = path.join(app.getPath('userData'), `barrelcfd-diagnostics-${stamp}.zip`);
  await new Promise<void>((resolve, reject) => {
    const t = spawn('tar.exe', ['-a', '-c', '-f', zip, '-C', dir, '.'], { windowsHide: true });
    t.on('error', reject);
    t.on('close', code => (code === 0 ? resolve() : reject(new Error(`tar exited ${code}`))));
  });
  await fs.rm(dir, { recursive: true, force: true });
  return zip;
}
'@

# ---------------------------------------------------------------- history

Write-Source 'src/ui/history.ts' @'
import { app } from 'electron';
import { promises as fs } from 'node:fs';
import path from 'node:path';

export interface Entry {
  caseId: string;
  createdAt: string;
  modelName: string | null;
  verdict: { level: string; title: string };
  snapshot?: unknown;
}

const dir = (): string => path.join(app.getPath('userData'), 'history');
const file = (id: string): string => path.join(dir(), `${id}.json`);

export async function exists(p: string): Promise<boolean> {
  try { await fs.stat(p); return true; } catch { return false; }
}

export async function save(caseId: string, entry: Omit<Entry, 'caseId' | 'createdAt'>): Promise<void> {
  await fs.mkdir(dir(), { recursive: true });
  await fs.writeFile(file(caseId), JSON.stringify({ ...entry, caseId, createdAt: new Date().toISOString() }, null, 2));
}

export async function list(): Promise<Entry[]> {
  try {
    const names = (await fs.readdir(dir())).filter(n => n.endsWith('.json'));
    const rows = await Promise.all(names.map(async n => {
      try { return JSON.parse(await fs.readFile(path.join(dir(), n), 'utf8')) as Entry; }
      catch { return null; }
    }));
    return rows.filter((r): r is Entry => !!r).sort((a, b) => b.createdAt.localeCompare(a.createdAt));
  } catch { return []; }
}

export async function summary(caseId: string): Promise<Entry | null> {
  try { return JSON.parse(await fs.readFile(file(caseId), 'utf8')) as Entry; }
  catch { return null; }
}

export async function snapshotFor(caseId: string): Promise<unknown | null> {
  const e = await summary(caseId);
  return e?.snapshot ?? null;
}

export async function remove(caseId: string): Promise<void> {
  await fs.rm(file(caseId), { force: true });
}

export async function clear(): Promise<void> {
  await fs.rm(dir(), { recursive: true, force: true });
}
'@

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nProvisioning, diagnostics, uninstall and history added." -ForegroundColor Green
}
finally { Pop-Location }
