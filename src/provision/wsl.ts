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
