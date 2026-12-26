import { app, crashReporter, dialog, shell } from 'electron';
import { appendFile, mkdir, readdir, rm, stat, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { BUILD } from './buildinfo.js';
import { collectContext } from './ui/context.js';

/**
 * Local-only crash capture. Nothing leaves the machine: reports are JSON files
 * under userData/crashes and lines under logs/crash.log. crashReporter is started
 * with uploadToServer:false so a renderer crash lands in the same folder rather
 * than in a queue waiting for a submitURL.
 */

const MAX_REPORTS = 25;
const MAX_LOG = 512 * 1024;
let started = false;
let talking = false;

export const crashDir = (): string => path.join(app.getPath('userData'), 'crashes');
const logFile = (): string => path.join(app.getPath('userData'), 'logs', 'crash.log');
const stamp = (): string => new Date().toISOString().replace(/[:.]/g, '-');

export async function ensureCrashDir(): Promise<void> {
  await mkdir(crashDir(), { recursive: true });
}

async function note(line: string): Promise<void> {
  try {
    const f = logFile();
    await mkdir(path.dirname(f), { recursive: true });
    await appendFile(f, `${new Date().toISOString()} ${line}\n`);
    if ((await stat(f)).size > MAX_LOG) await appendFile(f, '[log capped — newest entries stop being appended]\n');
  } catch {
    // logging must never be the thing that fails
  }
}

async function prune(): Promise<void> {
  try {
    const files = (await readdir(crashDir())).filter(f => f.endsWith('.json')).sort();
    for (const f of files.slice(0, Math.max(0, files.length - MAX_REPORTS))) {
      await rm(path.join(crashDir(), f), { force: true });
    }
  } catch { /* best effort */ }
}

function safeContext(): Record<string, unknown> {
  try { return collectContext(); } catch { return { unavailable: true }; }
}

async function record(kind: string, detail: Record<string, unknown>): Promise<string | null> {
  try {
    await ensureCrashDir();
    const file = path.join(crashDir(), `${stamp()}-${kind}.json`);
    await writeFile(file, JSON.stringify({
      at: new Date().toISOString(), kind,
      app: app.getVersion(), build: BUILD,
      platform: process.platform, arch: process.arch,
      versions: process.versions,
      context: safeContext(),
      ...detail,
    }, null, 2));
    await prune();
    await note(`${kind} — ${String(detail.message ?? detail.reason ?? 'no message')}`);
    return file;
  } catch {
    return null;
  }
}

/** One dialog at a time; a crash storm should not stack twenty of them. */
async function tell(file: string | null, message: string): Promise<void> {
  if (talking || !app.isReady()) return;
  talking = true;
  try {
    const r = await dialog.showMessageBox({
      type: 'error', noLink: true,
      title: 'BarrelCFD hit a problem',
      message: 'Something went wrong that BarrelCFD did not plan for.',
      detail: `${message}\n\nA report was saved on this PC. Nothing was sent anywhere.`,
      buttons: ['Keep working', 'Show report folder'],
      defaultId: 0, cancelId: 0,
    });
    if (r.response === 1 && file) shell.showItemInFolder(file);
  } catch {
    // a dialog failure must not escalate
  } finally {
    talking = false;
  }
}

export function startCrashCapture(): void {
  if (started) return;
  started = true;

  crashReporter.start({
    productName: 'BarrelCFD',
    companyName: 'BarrelCFD',
    uploadToServer: false,
    compress: true,
  });

  process.on('uncaughtException', (err) => {
    void (async () => {
      const file = await record('main-uncaught', { message: err.message, stack: err.stack, name: err.name });
      await tell(file, err.message);
    })();
  });

  process.on('unhandledRejection', (reason) => {
    void (async () => {
      const err = reason instanceof Error ? reason : new Error(String(reason));
      const file = await record('main-rejection', { message: err.message, stack: err.stack });
      await tell(file, err.message);
    })();
  });

  app.on('render-process-gone', (_e, wc, details) => {
    void (async () => {
      if (details.reason === 'clean-exit') return;
      const file = await record('renderer-gone', {
        reason: details.reason, exitCode: details.exitCode, url: wc.getURL(),
      });
      await tell(file, `The window process stopped (${details.reason}).`);
    })();
  });

  app.on('child-process-gone', (_e, details) => {
    void (async () => {
      if (details.reason === 'clean-exit') return;
      await record('child-gone', {
        reason: details.reason, exitCode: details.exitCode, type: details.type, name: details.name,
      });
    })();
  });

  void note(`capture started — ${app.getVersion()} ${BUILD.commit.slice(0, 8)}`);
}
