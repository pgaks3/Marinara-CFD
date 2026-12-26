#requires -Version 5.1
# BarrelCFD — packaging config, asar-safe paths, window caption.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

[IO.File]::WriteAllText((Join-Path $Path 'src\paths.ts'), @'
import path from 'node:path';
import { app } from 'electron';

/** Reads resolve inside the app directory; asar is transparent to fs and loadFile. */
const root = path.join(app.getAppPath(), 'dist');

export const uiPath = (file: string): string => path.join(root, 'ui', 'screens', file);
export const assetPath = (rel: string): string => path.join(root, rel);
'@)
Write-Host '  paths.ts' -ForegroundColor DarkGreen

$tp = Join-Path $Path 'src\ui\screens\run.ts'
$t = [IO.File]::ReadAllText($tp, [Text.Encoding]::UTF8)
if (-not $t.Contains('document.title')) {
    $t = $t.Replace('  done = true;', "  done = true;`n  document.title = 'BarrelCFD results';")
    [IO.File]::WriteAllText($tp, $t, $Utf8)
    Write-Host '  window caption' -ForegroundColor DarkGreen
}

$gi = Join-Path $Path '.gitignore'
$g = [IO.File]::ReadAllText($gi)
if (-not $g.Contains('release/')) {
    [IO.File]::WriteAllText($gi, $g.TrimEnd() + "`nrelease/`n", $Utf8)
    Write-Host '  ignore release/' -ForegroundColor DarkGreen
}

node -e 'const fs=require("fs");const p=JSON.parse(fs.readFileSync("package.json","utf8"));p.author="pgaks3";p.scripts=p.scripts||{};p.scripts.dist="npm run build && electron-builder --win";p.build={appId:"ai.barrelcfd.app",productName:"BarrelCFD",directories:{output:"release",buildResources:"installer"},files:["dist/**/*","package.json"],win:{target:["nsis"],icon:"installer/barrelcfd.ico"},nsis:{oneClick:true,perMachine:false,createDesktopShortcut:true,artifactName:"${productName}-Setup-${version}.${ext}"}};fs.writeFileSync("package.json",JSON.stringify(p,null,2)+"\n")'
if ($LASTEXITCODE -ne 0) { throw 'package.json update failed' }
Write-Host '  package.json build config' -ForegroundColor DarkGreen

Write-Host "`nInstalling electron-builder..." -ForegroundColor Cyan
npm install --save-dev electron-builder --no-audit --no-fund
if ($LASTEXITCODE -ne 0) { throw 'electron-builder install failed' }

Write-Host "`nBuilding..." -ForegroundColor Cyan
npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "chore: packaging config, asar-safe paths"
git push
Write-Host "`nCommitted and pushed. Run npm run dist to produce the installer." -ForegroundColor Green
}
finally { Pop-Location }