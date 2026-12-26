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
