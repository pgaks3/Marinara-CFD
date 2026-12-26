import { app, ipcMain, type BrowserWindow, type IpcMain } from 'electron';

/**
 * Breadcrumb trail for crash reports. Holds the current screen, the facts the
 * screens have declared, and a short ring of recent IPC calls with timings, so a
 * report says what was being attempted rather than only how it failed.
 * Local-only, same as the reports themselves.
 */

const RECENT = 12;
const STRING_CAP = 160;

let win: BrowserWindow | null = null;
let screen = 'unknown';
let screenAt = Date.now();
const facts: Record<string, unknown> = {};
const recent: Array<Record<string, unknown>> = [];

export function bindWindow(w: BrowserWindow): void {
  win = w;
}

export function setScreen(name: string): void {
  if (name === screen) return;
  screen = name;
  screenAt = Date.now();
}

export function noteContext(patch: Record<string, unknown>): void {
  Object.assign(facts, patch);
}

function push(entry: Record<string, unknown>): void {
  recent.push(entry);
  if (recent.length > RECENT) recent.shift();
}

function summarise(args: unknown[]): unknown {
  return args.map((a) => {
    if (a === null || typeof a !== 'object') {
      return typeof a === 'string' && a.length > STRING_CAP ? `${a.slice(0, STRING_CAP)}…` : a;
    }
    if (Array.isArray(a)) return `[${a.length} items]`;
    const keys = Object.keys(a as object);
    const scalars: Record<string, unknown> = {};
    for (const k of keys.slice(0, 12)) {
      const v = (a as Record<string, unknown>)[k];
      if (v === null || ['string', 'number', 'boolean'].includes(typeof v)) {
        scalars[k] = typeof v === 'string' && v.length > STRING_CAP ? `${v.slice(0, STRING_CAP)}…` : v;
      }
    }
    return { keys, scalars };
  });
}

export function watchIpc(ipc: IpcMain): void {
  const original = ipc.handle.bind(ipc);
  ipc.handle = ((channel: string, listener: (...a: unknown[]) => unknown) =>
    original(channel, async (event, ...args) => {
      const started = Date.now();
      try {
        const out = await (listener as (...x: unknown[]) => Promise<unknown>)(event, ...args);
        push({ channel, ms: Date.now() - started, ok: true, args: summarise(args) });
        return out;
      } catch (e) {
        push({ channel, ms: Date.now() - started, ok: false, error: (e as Error).message, args: summarise(args) });
        throw e;
      }
    })) as unknown as typeof ipc.handle;
}

export function collectContext(): Record<string, unknown> {
  let bounds: unknown = null;
  try {
    if (win && !win.isDestroyed()) {
      bounds = { ...win.getBounds(), focused: win.isFocused(), visible: win.isVisible() };
    }
  } catch {
    bounds = 'unavailable';
  }

  return {
    screen,
    screenAgeMs: Date.now() - screenAt,
    packaged: app.isPackaged,
    locale: app.getLocale(),
    window: bounds,
    rssMb: Math.round(process.memoryUsage().rss / 1048576),
    uptimeMs: Math.round(process.uptime() * 1000),
    ...facts,
    lastIpc: [...recent],
  };
}

export const defaultIpc: IpcMain = ipcMain;
