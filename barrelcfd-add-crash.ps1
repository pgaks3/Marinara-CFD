#requires -Version 7.0
<#
  BarrelCFD — additive module: local crash capture, installer icon, diagnostics inclusion.
  Run AFTER barrelcfd-add-screens.ps1, into the same -Path.

  Usage:
    pwsh -ExecutionPolicy Bypass -File .\barrelcfd-add-crash.ps1 -Path C:\dev\barrelcfd
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

if (-not (Test-Path (Join-Path $Path 'src\ui\main.ts'))) {
    throw "Screens not found at $Path — run barrelcfd-add-screens.ps1 first."
}

function Write-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][AllowEmptyString()][string]$Body)
    $full = Join-Path $Path $Rel
    $dir = Split-Path -Parent $full
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ((Test-Path -LiteralPath $full) -and -not $Force) { Write-Host "  skip $Rel"; return }
    [IO.File]::WriteAllText($full, ($Body.Trim() -replace "`r`n", "`n") + "`n", $Utf8)
    Write-Host "  wrote $Rel"
}

function Patch-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][string]$Anchor, [Parameter(Mandatory)][string]$Insert, [Parameter(Mandatory)][string]$Marker)
    $full = Join-Path $Path $Rel
    $text = [IO.File]::ReadAllText($full)
    if ($text.Contains($Marker)) { Write-Host "  patched $Rel (already)"; return }
    if (-not $text.Contains($Anchor)) { throw "patch anchor missing in ${Rel}: $Anchor" }
    [IO.File]::WriteAllText($full, $text.Replace($Anchor, $Anchor + $Insert), $Utf8)
    Write-Host "  patched $Rel"
}

Push-Location $Path
try {

# ---------------------------------------------------------------- crash capture

Write-Source 'src/crash.ts' @'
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
'@

Write-Source 'scripts/make-icon.mjs' @'
#!/usr/bin/env node
/**
 * Generates installer/barrelcfd.ico and installer/barrelcfd-256.png with no
 * dependencies: PNG chunks are written by hand and deflated with node:zlib.
 * Placeholder art — a suppressor cross-section — meant to be replaced by a real
 * asset before release. Run: npm run icon
 */
import { deflateSync } from 'node:zlib';
import { mkdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const OUT = path.resolve('installer');
const SIZES = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256];
const SS = 4;

const BG_TOP = [12, 24, 38];
const BG_BOT = [24, 54, 84];
const STEEL = [206, 218, 228];
const SHADE = [120, 140, 158];
const BORE = [8, 16, 26];
const HOT = [244, 146, 62];

const lerp = (a, b, t) => a + (b - a) * t;
const mix = (a, b, t) => [lerp(a[0], b[0], t), lerp(a[1], b[1], t), lerp(a[2], b[2], t)];

function sdRoundRect(x, y, cx, cy, hw, hh, r) {
  const qx = Math.abs(x - cx) - (hw - r);
  const qy = Math.abs(y - cy) - (hh - r);
  return Math.min(Math.max(qx, qy), 0) + Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) - r;
}

function sdCapsule(x, y, ax, ay, bx, by, r) {
  const dx = bx - ax, dy = by - ay;
  const t = Math.max(0, Math.min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(x - (ax + dx * t), y - (ay + dy * t)) - r;
}

function colorAt(x, y) {
  if (sdRoundRect(x, y, 0.5, 0.5, 0.455, 0.455, 0.19) > 0) return [0, 0, 0, 0];

  let c = mix(BG_TOP, BG_BOT, Math.min(1, Math.max(0, y)));

  if (sdCapsule(x, y, 0.30, 0.5, 0.70, 0.5, 0.19) <= 0) c = mix(STEEL, SHADE, Math.abs(y - 0.5) * 2.1);
  for (const px of [0.385, 0.525, 0.665]) {
    if (sdRoundRect(x, y, px, 0.5, 0.021, 0.145, 0.018) <= 0) c = mix(c, SHADE, 0.55);
  }
  if (sdCapsule(x, y, 0.10, 0.5, 0.90, 0.5, 0.062) <= 0) c = BORE;
  if (Math.hypot(x - 0.145, y - 0.5) < 0.085) c = mix(c, HOT, 0.85);
  if (Math.hypot(x - 0.865, y - 0.5) < 0.05) c = mix(c, HOT, 0.45);

  return [c[0], c[1], c[2], 255];
}

function render(size) {
  const big = size * SS;
  const buf = Buffer.alloc(size * size * 4);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      let r = 0, g = 0, b = 0, a = 0;
      for (let sy = 0; sy < SS; sy++) {
        for (let sx = 0; sx < SS; sx++) {
          const p = colorAt((x * SS + sx + 0.5) / big, (y * SS + sy + 0.5) / big);
          r += p[0] * p[3]; g += p[1] * p[3]; b += p[2] * p[3]; a += p[3];
        }
      }
      const n = SS * SS;
      const i = (y * size + x) * 4;
      buf[i + 3] = Math.round(a / n);
      if (a > 0) {
        buf[i] = Math.round(r / a);
        buf[i + 1] = Math.round(g / a);
        buf[i + 2] = Math.round(b / a);
      }
    }
  }
  return buf;
}

const TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (const byte of buf) c = TABLE[(c ^ byte) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function chunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type, 'latin1'), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(body));
  return Buffer.concat([len, body, crc]);
}

function png(rgba, w, h) {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w, 0);
  ihdr.writeUInt32BE(h, 4);
  ihdr[8] = 8;
  ihdr[9] = 6;
  const stride = w * 4 + 1;
  const raw = Buffer.alloc(stride * h);
  for (let y = 0; y < h; y++) rgba.copy(raw, y * stride + 1, y * w * 4, (y + 1) * w * 4);
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ]);
}

mkdirSync(OUT, { recursive: true });

const images = SIZES.map((s) => ({ size: s, data: png(render(s), s, s) }));

const header = Buffer.alloc(6);
header.writeUInt16LE(0, 0);
header.writeUInt16LE(1, 2);
header.writeUInt16LE(images.length, 4);

let offset = 6 + images.length * 16;
const entries = [];
for (const img of images) {
  const e = Buffer.alloc(16);
  e[0] = img.size === 256 ? 0 : img.size;
  e[1] = img.size === 256 ? 0 : img.size;
  e.writeUInt16LE(1, 4);
  e.writeUInt16LE(32, 6);
  e.writeUInt32LE(img.data.length, 8);
  e.writeUInt32LE(offset, 12);
  offset += img.data.length;
  entries.push(e);
}

writeFileSync(path.join(OUT, 'barrelcfd.ico'), Buffer.concat([header, ...entries, ...images.map(i => i.data)]));
writeFileSync(path.join(OUT, 'barrelcfd-256.png'), images[images.length - 1].data);

console.log(`wrote installer/barrelcfd.ico (${SIZES.join(', ')}) and installer/barrelcfd-256.png`);
'@

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "import type { UiSnapshot } from './specFromState.js';" `
    -Insert "`nimport { startCrashCapture } from '../crash.js';" `
    -Marker 'startCrashCapture'

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "let detail: 'draft' | 'standard' | 'high' = 'standard';" `
    -Insert "`n`nstartCrashCapture();" `
    -Marker 'startCrashCapture()'

Patch-Source -Rel 'src/ui/menu.ts' `
    -Anchor "import { BUILD } from '../buildinfo.js';" `
    -Insert "`nimport { crashDir, ensureCrashDir } from '../crash.js';" `
    -Marker 'crashDir'

Patch-Source -Rel 'src/ui/menu.ts' `
    -Anchor "{ label: 'Open logs folder', click: () => shell.showItemInFolder(logPath('provision')) }," `
    -Insert "`n        { label: 'Open crash reports folder', click: async () => { await ensureCrashDir(); shell.showItemInFolder(crashDir()); } }," `
    -Marker 'crash reports folder'

# ---------------------------------------------------------------- diagnostics

Patch-Source -Rel 'src/provision/diagnostics.ts' `
    -Anchor "import { read as readState } from './state.js';" `
    -Insert "`nimport { crashDir } from '../crash.js';" `
    -Marker 'crashDir'

Patch-Source -Rel 'src/provision/diagnostics.ts' `
    -Anchor "  await fs.writeFile(path.join(dir, 'provision.log'), await readLog('provision'));" `
    -Insert @'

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
'@ `
    -Marker 'crashOut'

Push-Location $Path
try {
    node -e "const fs=require('fs');const p=JSON.parse(fs.readFileSync('package.json','utf8'));p.scripts.icon='node scripts/make-icon.mjs';fs.writeFileSync('package.json',JSON.stringify(p,null,2)+'\n')"
    node scripts/make-icon.mjs
    if ($LASTEXITCODE -ne 0) { throw 'icon generation failed' }
}
finally { Pop-Location }

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nCrash capture, icon, menu and diagnostics wired." -ForegroundColor Green
}
finally { Pop-Location }
