import { app } from 'electron';
import { appendFile, mkdir, rename, stat } from 'node:fs/promises';
import path from 'node:path';

const MAX = 512 * 1024;
const file = (name: string): string => path.join(app.getPath('userData'), 'logs', `${name}.log`);

export const logPath = (name: string): string => file(name);

export async function appendLog(name: string, line: string): Promise<void> {
  const f = file(name);
  await mkdir(path.dirname(f), { recursive: true });
  try {
    if ((await stat(f)).size > MAX) await rename(f, `${f}.1`);
  } catch { /* first write, or nothing to rotate */ }
  await appendFile(f, `${new Date().toISOString()} ${line}\n`);
}

export async function readLog(name: string, tailLines = 400): Promise<string> {
  try {
    const text = await (await import('node:fs/promises')).readFile(file(name), 'utf8');
    return text.split('\n').slice(-tailLines).join('\n');
  } catch { return '(no log)'; }
}
