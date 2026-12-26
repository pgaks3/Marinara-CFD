#requires -Version 5.1
# BarrelCFD — pre-release: CSP, accessibility, icon, log rotation, README, GPL notice.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)
$bom = [Text.UTF8Encoding]::new($true)

$CSP = '<meta http-equiv="Content-Security-Policy" content="default-src ''self'' file:; script-src ''self'' file: ''unsafe-inline''; style-src ''self'' ''unsafe-inline''; img-src ''self'' file: data: blob:; media-src ''self'' file:; connect-src ''self'' file:; font-src ''self''">'
$FOCUS = ':focus-visible{outline:2px solid var(--acc);outline-offset:2px}'

function Patch-Html {
    param([string]$Rel, [string]$Find, [string]$With)
    $full = Join-Path $Path $Rel
    $t = [IO.File]::ReadAllText($full, [Text.Encoding]::UTF8)
    if ($t.Contains($With.Substring(0, [Math]::Min(24, $With.Length))) -and $With.StartsWith('<meta http-equiv')) {
        Write-Host "  $Rel already has CSP" -ForegroundColor DarkGray; return
    }
    if (-not $t.Contains($Find)) { throw "anchor missing in ${Rel}: $Find" }
    [IO.File]::WriteAllText($full, $t.Replace($Find, $With), $bom)
    Write-Host "  patched $Rel" -ForegroundColor DarkGreen
}

Push-Location $Path
try {

# ---------------------------------------------------------------- CSP + lang + focus
foreach ($screen in @('review', 'run', 'setup')) {
    Patch-Html -Rel "src/ui/screens/$screen.html" `
        -Find '<html><head><meta charset="utf-8">' `
        -With "<html lang=`"en`"><head><meta charset=`"utf-8`">`n$CSP"
    Patch-Html -Rel "src/ui/screens/$screen.html" `
        -Find '*{box-sizing:border-box}' `
        -With "*{box-sizing:border-box}`n$FOCUS"
}

# ---------------------------------------------------------------- labels
$labels = @(
    @('id="pick"', 'id="pick" aria-label="Load a STEP file"'),
    @('id="type"', 'id="type" aria-label="Suppressor type"'),
    @('id="cart"', 'id="cart" aria-label="Cartridge"'),
    @('id="mat"', 'id="mat" aria-label="Material"'),
    @('id="shots"', 'id="shots" aria-label="Shots"'),
    @('id="detail"', 'id="detail" aria-label="Mesh detail"'),
    @('id="insert"', 'id="insert" aria-label="Blast chamber insert"'),
    @('id="brake"', 'id="brake" aria-label="Brake material"'),
    @('id="orient"', 'id="orient" aria-label="Print orientation"'),
    @('id="rpm"', 'id="rpm" aria-label="Rounds per minute"'),
    @('id="barrelMm"', 'id="barrelMm" aria-label="Barrel length in millimetres"'),
    @('id="chamberMm"', 'id="chamberMm" aria-label="Chamber length in millimetres"'),
    @('id="portRowMm"', 'id="portRowMm" aria-label="Port row distance in millimetres"'),
    @('id="wallMm"', 'id="wallMm" aria-label="Wall thickness in millimetres"'),
    @('id="twistIn"', 'id="twistIn" aria-label="Barrel twist, inches per turn"'),
    @('id="preview"', 'id="preview" role="img" aria-label="Model preview"'),
    @('id="advToggle"', 'id="advToggle" aria-expanded="false"')
)
$rp = Join-Path $Path 'src\ui\screens\review.html'
$rt = [IO.File]::ReadAllText($rp, [Text.Encoding]::UTF8)
foreach ($p in $labels) { if ($rt.Contains($p[0]) -and -not $rt.Contains($p[1])) { $rt = $rt.Replace($p[0], $p[1]) } }
[IO.File]::WriteAllText($rp, $rt, $bom)
Write-Host '  labelled review controls' -ForegroundColor DarkGreen

# ---------------------------------------------------------------- keyboard on pathways
$rr = Join-Path $Path 'src\ui\screens\review.ts'
$rtext = ([IO.File]::ReadAllText($rr, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
$oldAttr = 'data-a="sel" data-b="${row.id}" data-c="${p.id}" style='
$newAttr = 'data-a="sel" data-b="${row.id}" data-c="${p.id}" role="button" tabindex="0" style='
if (-not $rtext.Contains($oldAttr)) { throw 'pathway row attribute not found' }
$rtext = $rtext.Replace($oldAttr, $newAttr)

$anchor = '$(''queue'').addEventListener(''input'', (ev) => {'
$keyHandler = @'
$('queue').addEventListener('keydown', (ev) => {
  const row = (ev.target as HTMLElement).closest('[data-a="sel"]') as HTMLElement | null;
  if (!row || ev.target !== row) return;
  if (ev.key !== 'Enter' && ev.key !== ' ') return;
  ev.preventDefault();
  st.select(row.dataset.b!, row.dataset.c!, ev.ctrlKey || ev.metaKey);
  render();
});

'@ -replace "`r`n", "`n"
if (-not $rtext.Contains($anchor)) { throw 'input listener anchor missing' }
$rtext = $rtext.Replace($anchor, $keyHandler + $anchor)

$advOld = '$(''advToggle'').onclick = () => $(''adv'').classList.toggle(''hid'');'
$advNew = @'
$('advToggle').onclick = () => {
  const open = $('adv').classList.toggle('hid');
  $('advToggle').setAttribute('aria-expanded', String(!open));
};

'@ -replace "`r`n", "`n"
if ($rtext.Contains($advOld)) { $rtext = $rtext.Replace($advOld, $advNew) }

[IO.File]::WriteAllText($rr, $rtext, $Utf8)
Write-Host '  keyboard path selection' -ForegroundColor DarkGreen

# ---------------------------------------------------------------- log rotation
$lp = Join-Path $Path 'src\provision\log.ts'
$lt = [IO.File]::ReadAllText($lp, [Text.Encoding]::UTF8)
$lt = $lt.Replace("import { appendFile, mkdir, stat } from 'node:fs/promises';", "import { appendFile, mkdir, rename, stat } from 'node:fs/promises';")
$oldBody = @'
export async function appendLog(name: string, line: string): Promise<void> {
  const f = file(name);
  await mkdir(path.dirname(f), { recursive: true });
  await appendFile(f, `${new Date().toISOString()} ${line}\n`);
  try {
    if ((await stat(f)).size > MAX) await appendFile(f, '\n[truncated]\n');
  } catch { /* ignore */ }
}
'@ -replace "`r`n", "`n"
$newBody = @'
export async function appendLog(name: string, line: string): Promise<void> {
  const f = file(name);
  await mkdir(path.dirname(f), { recursive: true });
  try {
    if ((await stat(f)).size > MAX) await rename(f, `${f}.1`);
  } catch { /* first write, or nothing to rotate */ }
  await appendFile(f, `${new Date().toISOString()} ${line}\n`);
}
'@ -replace "`r`n", "`n"
if (-not $lt.Contains($oldBody)) { throw 'appendLog body not found' }
$lt = $lt.Replace($oldBody, $newBody)
[IO.File]::WriteAllText($lp, $lt, $Utf8)
Write-Host '  log rotation' -ForegroundColor DarkGreen

# ---------------------------------------------------------------- window icon
$mp = Join-Path $Path 'src\ui\main.ts'
$mt = [IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)
$iconAnchor = 'win = new BrowserWindow({ width: 1180, height: 840,'
if (-not $mt.Contains('icon: path.join')) {
    if (-not $mt.Contains($iconAnchor)) { throw 'BrowserWindow anchor missing' }
    $mt = $mt.Replace($iconAnchor, "win = new BrowserWindow({ width: 1180, height: 840,`n    icon: path.join(app.getAppPath(), 'installer', 'barrelcfd-256.png'),")
    [IO.File]::WriteAllText($mp, $mt, $Utf8)
    Write-Host '  window icon' -ForegroundColor DarkGreen
}

# ---------------------------------------------------------------- package script
node -e "const fs=require('fs');const p=JSON.parse(fs.readFileSync('package.json','utf8'));p.scripts=p.scripts||{};p.scripts.icon='node scripts/make-icon.mjs';fs.writeFileSync('package.json',JSON.stringify(p,null,2)+'\n')"
if ($LASTEXITCODE -ne 0) { throw 'package.json update failed' }

# ---------------------------------------------------------------- README
[IO.File]::WriteAllText((Join-Path $Path 'README.md'), @'
# BarrelCFD

A Windows case builder for OpenFOAM barrel and suppressor studies, aimed at
designers rather than CFD engineers. You load a STEP file, confirm what the
parser found, choose a cartridge and material, and get a verdict in designer
language: will the wall survive the string, and does the gas go where the
geometry says it should.

## Status

Early. The UI, case writer, burst loop, verdict and history round trip work
against a mock backend. Real solving needs the WSL provisioning step, which is
written but has not yet been run end to end.

- [x] Backend abstraction (wsl, bluecfd, mock)
- [x] POSIX quoting, path translation, cancellable jobs
- [x] Case writer, burst loop, verdict, area report
- [x] Review, run and setup screens
- [x] History, restore, diagnostics
- [ ] STEP parse against real gmsh
- [ ] Provisioning verified on a clean machine
- [ ] Installer

## Prerequisites

- Windows 10 21H2+ or Windows 11
- Node 22+
- PowerShell 7+ (the bootstrap scripts declare it; the fix scripts run on 5.1)
- WSL2 with virtualisation enabled, for anything past the mock

## Build

    npm ci
    npm run typecheck
    npm run build
    npm run dev

`npm run dev` builds and launches. The mock backend is used automatically in
development when WSL is unavailable, with a fixed three-baffle stand-in model so
the interface can be exercised without OpenFOAM.

## Verify

    npm run selftest

Covers quoting, path translation, event parsing, cancellation, verdict ordering,
pathway split and merge, and porous coefficients.

## Layout

    src/backend   solver backends and the job runner
    src/case      parser, writer, burst loop, verdict, area report
    src/provision WSL setup, fetch with checksum, diagnostics, uninstall
    src/ui        main process, preload bridge, screens

## Known limits

- Wall temperature comes from the burst model, not from the solver, until
  field output is wired through.
- Peak pressure is not reported yet.
- Twist is recorded in the case but not modelled.

## Licensing

BarrelCFD bundles and drives OpenFOAM (GPL-3.0) and gmsh (GPL-2.0+). See
THIRD-PARTY.md for the source offer.
'@)
Write-Host '  README' -ForegroundColor DarkGreen

[IO.File]::WriteAllText((Join-Path $Path 'THIRD-PARTY.md'), @'
# Third-party components

BarrelCFD provisions the following inside a WSL distribution at setup time. It
does not ship them inside the installer; it installs them from the vendor
repositories.

## OpenFOAM v2406

- Licence: GPL-3.0
- Source: https://dl.openfoam.com/source/v2406/
- Project: https://www.openfoam.com/
- Installed by: `src/provision/provision.sh`, package `openfoam2406-dev` from the
  repository added by https://dl.openfoam.com/add-debian-repo.sh

BarrelCFD drives `rhoCentralFoam`, `blockMesh` and `snappyHexMesh` as separate
processes and writes case dictionaries against them. Because the binaries are
installed at setup rather than linked, the corresponding source is the upstream
release above; the exact version is pinned in `provision.sh`.

## gmsh

- Licence: GPL-2.0-or-later
- Source: https://gitlab.onelab.info/gmsh/gmsh
- Installed by: `src/provision/provision.sh`, package `gmsh` and the Python
  bindings via `pip3 install gmsh`

Used by `src/case/parse.py` to read STEP files.

## ffmpeg

- Licence: LGPL-2.1-or-later
- Source: https://ffmpeg.org/download.html
- Installed by: `src/provision/provision.sh`

Used to encode the per-shot overview video. Absence is not fatal.

## three.js

- Licence: MIT
- Source: https://github.com/mrdoob/three.js
- Vendored as an npm dependency

Used by `src/ui/screens/preview.ts` for the model preview.
'@)
Write-Host '  THIRD-PARTY.md' -ForegroundColor DarkGreen

# ---------------------------------------------------------------- build
Write-Host "`nGenerating icon..." -ForegroundColor Cyan
npm run icon
if ($LASTEXITCODE -ne 0) { throw 'icon generation failed' }

Write-Host "`nBuilding..." -ForegroundColor Cyan
npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "chore: CSP, accessibility, icon, log rotation, README, third-party notice"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }