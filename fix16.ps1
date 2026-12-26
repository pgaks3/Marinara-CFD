#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

$vp = Join-Path $Path 'src\case\verdict.ts'
$v = [IO.File]::ReadAllText($vp, [Text.Encoding]::UTF8)
$old = "title: 'Flow drifts as the can heats'"
if (-not $v.Contains($old)) { throw 'drift title not found' }
[IO.File]::WriteAllText($vp, $v.Replace($old, "title: 'Wall climbs as the string goes on'"), $Utf8)
Write-Host '  drift title' -ForegroundColor DarkGreen

$tp = Join-Path $Path 'src\ui\screens\run.ts'
$t = [IO.File]::ReadAllText($tp, [Text.Encoding]::UTF8)
$oldLine = '$(''title'').textContent = p.verdict.title;'
if (-not $t.Contains($oldLine)) { throw 'title line not found in run.ts' }
[IO.File]::WriteAllText($tp, $t.Replace($oldLine, '$(''title'').textContent = p.cancelled ? ''Stopped early'' : ''Results'';'), $Utf8)
Write-Host '  header no longer repeats the verdict' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "polish: header says Results, drift title matches what it measures"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }