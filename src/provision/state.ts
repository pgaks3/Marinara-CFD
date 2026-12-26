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
