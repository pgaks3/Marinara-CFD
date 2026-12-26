#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
        if off > 0.35 ** 2:
            continue
        plates.append(f)
'@ -replace "`r`n", "`n"

$new = @'
        if off > 0.35 ** 2:
            continue
        # A plate fills its own outline; a thread flank is a strip that does not.
        a0, a1 = others[0], others[1]
        footprint = (f['bbox'][a0 + 3] - f['bbox'][a0]) * (f['bbox'][a1 + 3] - f['bbox'][a1])
        if footprint <= 0 or f['area'] < footprint * 0.45:
            continue
        plates.append(f)
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$pp = Join-Path $Path 'src\case\parse.py'
$p = ([IO.File]::ReadAllText($pp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($p.Contains('fills its own outline')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $p.Contains($old)) { throw 'radius test has drifted' }
    [IO.File]::WriteAllText($pp, $p.Replace($old, $new), $Utf8)
    Write-Host '  footprint test added' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: require baffle candidates to fill their outline"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }