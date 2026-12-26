#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

$mp = Join-Path $Path 'src\ui\main.ts'
$m = [IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)
$oldSend = 'win.webContents.send(''setup:error'', `No simulation engine yet. ${(e as Error).message}`, ''check'');'
$newSend = 'win.webContents.send(''setup:error'', ''No simulation engine yet. Press Start to install it.'', ''check'', (e as Error).message);'
if (-not $m.Contains($oldSend)) { throw 'setup:error send not found' }
[IO.File]::WriteAllText($mp, $m.Replace($oldSend, $newSend), $Utf8)
Write-Host '  main.ts friendly message' -ForegroundColor DarkGreen

$sp = Join-Path $Path 'src\ui\screens\setup.ts'
$s = [IO.File]::ReadAllText($sp, [Text.Encoding]::UTF8)
$oldHandler = 'window.setup.onError((message: string, stage: string) => {'
$newHandler = 'window.setup.onError((message: string, stage: string, detail: string) => {'
if (-not $s.Contains($oldHandler)) { throw 'onError handler not found' }
$s = $s.Replace($oldHandler, $newHandler)
$oldValue = '$(''details'').value = `${stage}: ${message}`;'
$newValue = '$(''details'').value = `${stage}\n${detail}`;'
if (-not $s.Contains($oldValue)) { throw 'details assignment not found' }
[IO.File]::WriteAllText($sp, $s.Replace($oldValue, $newValue), $Utf8)
Write-Host '  setup.ts splits message and detail' -ForegroundColor DarkGreen

$gp = Join-Path $Path 'src\ui\global.d.ts'
$g = [IO.File]::ReadAllText($gp, [Text.Encoding]::UTF8)
$oldType = 'onError(cb: (message: string, stage: string) => void): void;'
$newType = 'onError(cb: (message: string, stage: string, detail: string) => void): void;'
if (-not $g.Contains($oldType)) { throw 'onError type not found' }
[IO.File]::WriteAllText($gp, $g.Replace($oldType, $newType), $Utf8)
Write-Host '  global.d.ts' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "polish: separate setup status line from technical detail"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }