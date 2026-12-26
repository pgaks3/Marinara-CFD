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
