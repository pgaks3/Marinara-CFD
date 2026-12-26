#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

$vp = [IO.File]::ReadAllText((Join-Path $Path 'src\case\verdict.ts'), [Text.Encoding]::UTF8)
if (-not $vp.Contains('Wall climbs as the string goes on')) { throw 'verdict.ts still has the old drift title' }
Write-Host '  verdict.ts already correct' -ForegroundColor DarkGray

$tp = Join-Path $Path 'src\ui\screens\run.ts'
$t = [IO.File]::ReadAllText($tp, [Text.Encoding]::UTF8)

if ($t.Contains('''Results''')) {
    Write-Host '  run.ts already correct' -ForegroundColor DarkGray
} else {
    $oldLine = '$(''title'').textContent = p.verdict.title;'
    $newLine = '$(''title'').textContent = p.cancelled ? ''Stopped early'' : ''Results'';'
    if (-not $t.Contains($oldLine)) { throw 'title line not found in run.ts' }
    [IO.File]::WriteAllText($tp, $t.Replace($oldLine, $newLine), $Utf8)
    Write-Host '  run.ts header' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "polish: header says Results instead of repeating the verdict"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }