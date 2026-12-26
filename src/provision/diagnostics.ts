import { app } from 'electron';
import { spawn } from 'node:child_process';
import { promises as fs } from 'node:fs';
import { cpus, freemem, release, totalmem } from 'node:os';
import path from 'node:path';
import { readLog } from './log.js';
import { read as readState } from './state.js';
import { crashDir } from '../crash.js';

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
  // Crashes: the newest reports plus the log tail. Ten is enough to show a
  // repeating fault without turning the zip into a megabyte of the same stack.
  const crashOut = path.join(dir, 'crashes');
  await fs.mkdir(crashOut, { recursive: true });
  let reports: string[] = [];
  try {
    reports = (await fs.readdir(crashDir())).filter(f => f.endsWith('.json')).sort().slice(-10);
    for (const f of reports) await fs.copyFile(path.join(crashDir(), f), path.join(crashOut, f));
  } catch { /* no crashes yet is the normal case */ }
  await fs.writeFile(path.join(crashOut, 'index.txt'),
    reports.length ? reports.map((f, i) => `${i + 1}. ${f}`).join('\n') : '(no crash reports)');
  await fs.writeFile(path.join(dir, 'crash.log'), await readLog('crash'));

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
