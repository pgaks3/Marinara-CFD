#requires -Version 7.0
<#
  BarrelCFD — additive module: path resolution, build info, backend entry, run handler,
  asset copy, plus the config and dependency corrections the typecheck needs.
  Run AFTER barrelcfd-add-provision.ps1, into the same -Path.
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

function Write-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][AllowEmptyString()][string]$Body)
    $full = Join-Path $Path $Rel
    $dir = Split-Path -Parent $full
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ((Test-Path -LiteralPath $full) -and -not $Force) { Write-Host "  skip  $Rel"; return }
    [IO.File]::WriteAllText($full, ($Body.Trim() -replace "`r`n", "`n") + "`n", $Utf8)
    Write-Host "  write $Rel"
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

# ---------------------------------------------------------------- wiring

Write-Source 'src/paths.ts' @'
import { app } from 'electron';
import path from 'node:path';

/** Packaged reads from resources; dev reads from dist, which is where assets land. */
const root = app.isPackaged ? process.resourcesPath : path.join(app.getAppPath(), 'dist');

export const uiPath = (file: string): string => path.join(root, 'ui', 'screens', file);
export const assetPath = (rel: string): string => path.join(root, rel);
'@

Write-Source 'src/buildinfo.ts' @'
export const BUILD = { commit: 'dev', date: 'unknown' };
'@

Write-Source 'src/backend/index.ts' @'
export { createBackend } from './factory.js';
'@

Write-Source 'scripts/copy-assets.mjs' @'
#!/usr/bin/env node
/** tsc emits only .js; the screens and the two scripts must be copied beside it. */
import { copyFileSync, mkdirSync } from 'node:fs';
import path from 'node:path';

const pairs = [
  ['src/ui/screens', 'dist/ui/screens', ['.html']],
  ['src/case', 'dist/case', ['.py']],
  ['src/provision', 'dist/provision', ['.sh']],
];

for (const [from, to, exts] of pairs) {
  mkdirSync(to, { recursive: true });
  const { readdirSync } = await import('node:fs');
  for (const name of readdirSync(from)) {
    if (!exts.some((e) => name.endsWith(e))) continue;
    copyFileSync(path.join(from, name), path.join(to, name));
  }
}
console.log('assets copied');
'@

Write-Source 'src/ui/runHandler.ts' @'
import type { Backend } from '../backend/types.js';
import { specFromState, type UiSnapshot } from './specFromState.js';
import { validateSpec } from '../case/validate.js';
import { verdictFor } from '../case/verdict.js';
import { isVerified } from '../case/verify.js';

export interface RunDeps {
  backend: Backend;
  send: (channel: string, ...args: unknown[]) => void;
  onCase?: (caseId: string) => void;
}

let active: AbortController | null = null;

export interface Issue { message: string }

/** Cheap checks only — nothing is written and no solver starts. */
export async function preflight(s: UiSnapshot): Promise<Issue[]> {
  const issues: Issue[] = [];
  if (!isVerified(s.baffles)) issues.push({ message: 'confirm the baffles before running' });
  try {
    const spec = specFromState(s);
    for (const v of validateSpec(spec)) issues.push({ message: v.message });
  } catch (e) {
    issues.push({ message: (e as Error).message });
  }
  return issues;
}

export async function startRun(s: UiSnapshot, deps: RunDeps): Promise<void> {
  const spec = specFromState(s);
  active = new AbortController();
  deps.onCase?.(spec.id);

  try {
    deps.send('run:progress', { phase: 'writing case', percent: 2 });
    const { writeCase } = await import('../case/writer.js');
    await writeCase(deps.backend, spec);

    const { burstRun } = await import('../case/burst.js');
    const results = await burstRun(deps.backend, spec, {
      signal: active.signal,
      onShot: (shot: number, total: number) =>
        deps.send('run:progress', { phase: 'solving', shot, shots: total, percent: 5 + (shot / total) * 85 }),
      onLog: (line: string) => deps.send('run:log', line),
    });

    const verdict = verdictFor({ results, spec, plannedShots: spec.burst.shots, hdtC: 180 });
    deps.send('run:done', {
      cancelled: false, verdict, caseId: spec.id, canRerun: true,
      areaReport: [], dead: [], wallPeakC: 0,
    });
  } catch (e) {
    deps.send('run:errors', [{ message: (e as Error).message }]);
  } finally {
    active = null;
  }
}

export async function cancelRun(): Promise<void> {
  active?.abort();
}
'@

# ---------------------------------------------------------------- config

Write-Source 'tsconfig.json' @'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "lib": ["ES2022", "DOM"],
    "types": ["node"],
    "rootDir": "src",
    "outDir": "dist",
    "strict": true,
    "exactOptionalPropertyTypes": false,
    "allowImportingTsExtensions": true,
    "noUnusedLocals": true,
    "noUnusedParameters": true,
    "skipLibCheck": true,
    "resolveJsonModule": true,
    "sourceMap": true,
    "declaration": false
  },
  "include": ["src/**/*.ts"]
}
'@

Patch-Source -Rel 'src/case/pathways.ts' `
    -Anchor 'export const RESOLVE_CELLS = 2;' `
    -Insert "`n`n/** Share of the plate that is open, for the sealed-disc check. */`nexport function openFraction(pathways: Pathway[], plateAreaMm2: number): number {`n  const open = pathways.filter(p => p.treatment !== 'lump').reduce((s, p) => s + p.areaMm2, 0);`n  return plateAreaMm2 > 0 ? open / plateAreaMm2 : 0;`n}" `
    -Marker 'export function openFraction'

Push-Location $Path
try {
    node -e "const fs=require('fs');const p=JSON.parse(fs.readFileSync('package.json','utf8'));p.main='dist/ui/main.js';p.devDependencies=p.devDependencies||{};p.devDependencies.electron='^33.0.0';p.devDependencies['@types/node']='^22.7.0';p.devDependencies.three='^0.169.0';p.devDependencies['@types/three']='^0.169.0';p.scripts=p.scripts||{};p.scripts.build='tsc -p tsconfig.json && node scripts/copy-assets.mjs';p.scripts.dev='npm run build && electron .';p.scripts.start='npm run build && electron .';fs.writeFileSync('package.json',JSON.stringify(p,null,2)+'\n')"
    if ($LASTEXITCODE -ne 0) { throw 'package.json update failed' }
}
finally { Pop-Location }

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nWiring, config, asset copy and scripts added." -ForegroundColor Green
}
finally { Pop-Location }
