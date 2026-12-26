#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

$tmp = Join-Path $Path 'scripts\_pkg.mjs'
[IO.File]::WriteAllText($tmp, @'
import { readFileSync, writeFileSync } from 'node:fs';
const p = JSON.parse(readFileSync('package.json', 'utf8'));
p.author = 'pgaks3';
p.scripts = p.scripts || {};
p.scripts.dist = 'npm run build && electron-builder --win';
p.build = {
  appId: 'ai.barrelcfd.app',
  productName: 'BarrelCFD',
  directories: { output: 'release', buildResources: 'installer' },
  files: ['dist/**/*', 'package.json'],
  win: { target: ['nsis'], icon: 'installer/barrelcfd.ico' },
  nsis: {
    oneClick: true,
    perMachine: false,
    createDesktopShortcut: true,
    artifactName: '${productName}-Setup-${version}.${ext}',
  },
};
writeFileSync('package.json', JSON.stringify(p, null, 2) + '\n');
console.log('package.json updated');
'@)
node $tmp
if ($LASTEXITCODE -ne 0) { throw 'package.json update failed' }
Remove-Item $tmp
Write-Host '  package.json build config' -ForegroundColor DarkGreen

Write-Host "`nInstalling electron-builder..." -ForegroundColor Cyan
npm install --save-dev electron-builder --no-audit --no-fund
if ($LASTEXITCODE -ne 0) { throw 'electron-builder install failed' }

Write-Host "`nBuilding..." -ForegroundColor Cyan
npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "chore: packaging config and electron-builder"
git push
Write-Host "`nCommitted and pushed. Run npm run dist to produce the installer." -ForegroundColor Green
}
finally { Pop-Location }