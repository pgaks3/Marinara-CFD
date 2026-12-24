#requires -Version 7.0
<#
  BarrelCFD — additive module: crash context (screen, state, recent IPC).
  Run AFTER barrelcfd-add-crash.ps1, into the same -Path.
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

if (-not (Test-Path (Join-Path $Path 'src\crash.ts'))) {
    throw "Crash module not found at $Path — run barrelcfd-add-crash.ps1 first."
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

# ---------------------------------------------------------------- crash context

Write-Source 'src/ui/context.ts' @'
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

/** Keep primitives, count arrays, take the first scalars of an object. */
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

/**
 * Wraps ipcMain.handle before any channel is registered, so every handler is
 * timed and its failure recorded without touching the handler bodies.
 */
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
'@

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "import { startCrashCapture } from '../crash.js';" `
    -Insert "`nimport { bindWindow, setScreen, noteContext, watchIpc } from './context.js';" `
    -Marker 'watchIpc'

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "startCrashCapture();" `
    -Insert "`nwatchIpc(ipcMain);" `
    -Marker 'watchIpc(ipcMain)'

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "webPreferences: { preload: fileURLToPath(new URL('./preload.js', import.meta.url)), contextIsolation: true } });" `
    -Insert "`n  bindWindow(win);" `
    -Marker 'bindWindow(win)'

$main = Join-Path $Path 'src\ui\main.ts'
$text = [IO.File]::ReadAllText($main)
$text = $text.Replace("win.loadFile(uiPath('review.html'))", "win.loadFile((setScreen('review'), uiPath('review.html')))")
$text = $text.Replace("win.loadFile(uiPath('setup.html'))", "win.loadFile((setScreen('setup'), uiPath('setup.html')))")
[IO.File]::WriteAllText($main, $text, $Utf8)
Write-Host "  screen labels bound to load calls"

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "    const model = await parseStep(backend, file);" `
    -Insert "`n    noteContext({ model: file, modelName: path.basename(file) });" `
    -Marker 'noteContext({ model: file'

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "  detail = s.detail;" `
    -Insert "`n  noteContext({ detail: s.detail, snapshotKeys: Object.keys(s), baffleCount: Array.isArray((s as any).baffles) ? (s as any).baffles.length : 0 });" `
    -Marker 'snapshotKeys'

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nCrash context wired." -ForegroundColor Green
}
finally { Pop-Location }
