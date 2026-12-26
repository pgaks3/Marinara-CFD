#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'

Push-Location $Path
try {
Get-Process BarrelCFD -ErrorAction SilentlyContinue | Stop-Process -Force

$tmp = Join-Path $Path 'scripts\_pkg3.mjs'
[IO.File]::WriteAllText($tmp, @'
import { readFileSync, writeFileSync } from 'node:fs';
const p = JSON.parse(readFileSync('package.json', 'utf8'));
const files = p.build.files ?? [];
const pat = '!node_modules/three/examples/**/*';
if (!files.includes(pat)) files.push(pat);
p.build.files = files;
writeFileSync('package.json', JSON.stringify(p, null, 2) + '\n');
console.log('files: ' + files.join(', '));
'@)
node $tmp
if ($LASTEXITCODE -ne 0) { throw 'package.json update failed' }
Remove-Item $tmp

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: keep three addons in the package"
git push

Write-Host "`nPackaging..." -ForegroundColor Cyan
npm run dist
if ($LASTEXITCODE -ne 0) { throw 'package failed' }

Write-Host "`nChecking the asar..." -ForegroundColor Cyan
node -e "const a=require('@electron/asar');const n=a.listPackage('release/win-unpacked/resources/app.asar').filter(p=>p.includes('examples')).length;console.log(n+' examples entries')"
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }