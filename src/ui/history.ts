import { app } from 'electron';
import { promises as fs } from 'node:fs';
import path from 'node:path';

export interface Entry {
  caseId: string;
  createdAt: string;
  modelName: string | null;
  verdict: { level: string; title: string };
  snapshot?: unknown;
  payload?: unknown;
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
