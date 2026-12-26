import { spawn } from 'node:child_process';
import { promises as fs } from 'node:fs';
import path from 'node:path';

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
    // wsl.exe writes UTF-16LE; the NULs survive a utf8 read and break comparison.
    p.on('close', () => {
      const names = out.replace(/\u0000/g, '').split(/\r?\n/).map(s => s.trim()).filter(Boolean);
      resolve(names.includes(DISTRO));
    });
  });
}

/** Returns true when Windows needs a restart before continuing. */
export async function enableFeatures(on: (s: Step) => void): Promise<boolean> {
  on({ stage: 'check', message: 'Checking Windows features', percent: 5 });
  const code = await run('dism.exe', ['/online', '/enable-feature', '/featurename:VirtualMachinePlatform', '/all', '/norestart']);
  if (code === 3010) { on({ stage: 'check', message: 'Restart needed to finish enabling features', percent: 8 }); return true; }
  return false;
}

/** WSL answers --status when it is already present, so exit 1 is not always a reboot. */
export async function wslPresent(): Promise<boolean> {
  return new Promise((resolve) => {
    const p = spawn('wsl.exe', ['--status'], { windowsHide: true });
    p.on('error', () => resolve(false));
    p.on('close', (code) => resolve(code === 0));
  });
}

/**
 * Only 3010 is a real restart signal. wsl --install exits 1 both when a reboot
 * is needed and when WSL is already present, and --status is unreliable with no
 * distro registered, so a failure here is not fatal: import reports properly.
 */
export async function installWsl(on: (s: Step) => void): Promise<boolean> {
  on({ stage: 'wsl', message: 'Installing the Linux layer', percent: 12 });
  const code = await run('wsl.exe', ['--install', '--no-distribution']);
  if (code === 3010) {
    on({ stage: 'wsl', message: 'Restart needed to finish installing WSL', percent: 15 });
    return true;
  }
  return false;
}

export async function importDistro(rootfs: string, target: string, on: (s: Step) => void): Promise<void> {
  await fs.mkdir(target, { recursive: true });
  for (const name of await fs.readdir(target)) {
    await fs.rm(path.join(target, name), { recursive: true, force: true });
  }
  on({ stage: 'import', message: 'Creating the engine', percent: 55 });

  const attempt = (): Promise<{ code: number; out: string }> => new Promise((resolve) => {
    const p = spawn('wsl.exe', ['--import', DISTRO, target, rootfs, '--version', '2'], { windowsHide: true });
    let out = '';
    p.stdout.on('data', (d) => { out += d; });
    p.stderr.on('data', (d) => { out += d; });
    p.on('error', (e) => resolve({ code: -1, out: e.message }));
    p.on('close', (code) => resolve({ code: code ?? 1, out }));
  });

  let r = await attempt();
  if (r.code !== 0) {
    // WSL may still be finishing its own installation; one retry covers the race.
    on({ stage: 'import', message: 'Retrying the engine image', percent: 56 });
    await new Promise((res) => setTimeout(res, 3000));
    r = await attempt();
  }
  if (r.code !== 0 && /ALREADY_EXISTS/i.test(r.out)) {
    // A registered distro whose disk went missing: drop it and try once more.
    await run('wsl.exe', ['--unregister', DISTRO]);
    r = await attempt();
  }
  if (r.code !== 0) {
    const err = new Error(`wsl --import failed (${r.code}): ${r.out.trim().slice(-300)}`) as Error & { stage?: string };
    err.stage = 'import';
    throw err;
  }
}

export async function terminate(): Promise<void> {
  if (!(await isInstalled())) return;
  await run('wsl.exe', ['--terminate', DISTRO]);
}

export async function unregister(): Promise<void> {
  if (!(await isInstalled())) return;
  await run('wsl.exe', ['--unregister', DISTRO]);
}
