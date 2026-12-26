#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {
Get-Process BarrelCFD -ErrorAction SilentlyContinue | Stop-Process -Force

$tmp = Join-Path $Path 'scripts\_pkg2.mjs'
[IO.File]::WriteAllText($tmp, @'
import { readFileSync, writeFileSync } from 'node:fs';
const p = JSON.parse(readFileSync('package.json', 'utf8'));
const files = p.build.files ?? [];
for (const pat of ['node_modules/**/*', 'installer/barrelcfd-256.png']) {
  if (!files.includes(pat)) files.push(pat);
}
p.build.files = files;
writeFileSync('package.json', JSON.stringify(p, null, 2) + '\n');
console.log('files: ' + files.join(', '));
'@)
node $tmp
if ($LASTEXITCODE -ne 0) { throw 'package.json update failed' }
Remove-Item $tmp

$pj = [IO.File]::ReadAllText((Join-Path $Path 'package.json'))
if ($pj -notmatch '"three"') { throw 'three is not in dependencies' }
Write-Host '  files patterns updated' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: ship runtime node_modules and the window icon"
git push

Write-Host "`nPackaging..." -ForegroundColor Cyan
npm run dist
if ($LASTEXITCODE -ne 0) { throw 'package failed' }

Write-Host "`nChecking the asar..." -ForegroundColor Cyan
node -e "const a=require('@electron/asar');const l=a.listPackage('release/win-unpacked/resources/app.asar');console.log(l.filter(p=>p.includes('node_modules/three')).length+' three entries')"
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }