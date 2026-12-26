#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {
$rp = Join-Path $Path 'src\ui\screens\review.ts'
$r = [IO.File]::ReadAllText($rp, [Text.Encoding]::UTF8)

$r = $r.Replace('No 3D preview with the mock engine', 'No 3D preview for this model')

$anchor = '  st.load(m.baffles, cell, m.geometry);'
if (-not $r.Contains('No baffle faces found')) {
    if (-not $r.Contains($anchor)) { throw 'model load line not found' }
    $insert = $anchor + "`n" + '  if (m.baffles.length === 0) {' + "`n" + '    $(''banner'').textContent = ''No baffle faces found - name them baffle_01, baffle_02 and re-export.'';' + "`n" + '    $(''banner'').classList.remove(''hid'');' + "`n" + '  }'
    $r = $r.Replace($anchor, $insert)
    Write-Host '  empty parse warns' -ForegroundColor DarkGreen
}

[IO.File]::WriteAllText($rp, $r, $Utf8)
Write-Host '  placeholder wording' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: warn when a parse finds no baffles, generalise placeholder"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }