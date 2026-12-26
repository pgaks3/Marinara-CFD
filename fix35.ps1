#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'

Push-Location $Path
try {
Get-Process BarrelCFD -ErrorAction SilentlyContinue | Stop-Process -Force

Write-Host '  moving three to dependencies' -ForegroundColor Cyan
npm install three --save-prod --no-audit --no-fund
if ($LASTEXITCODE -ne 0) { throw 'npm install failed' }

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "fix: three is a runtime dependency"
git push
if ($LASTEXITCODE -ne 0) { throw 'push failed' }

Write-Host "`nPackaging..." -ForegroundColor Cyan
npm run dist
if ($LASTEXITCODE -ne 0) { throw 'package failed' }

Write-Host "`nChecking the asar..." -ForegroundColor Cyan
node -e "const a=require('@electron/asar');const l=a.listPackage('release/win-unpacked/resources/app.asar');const t=l.filter(p=>p.includes('node_modules/three'));console.log(t.length+' three entries');console.log(t.slice(0,3).join('\n'))"
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }