#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
    reach = [max(f['bbox'][a + 3] for f in faces) - min(f['bbox'][a] for f in faces) for a in others]

    plates = []
    for f in thin:
        if f['area'] < widest * 0.15:
            continue
        if any((f['bbox'][a + 3] - f['bbox'][a]) < reach[k] * 0.5 for k, a in enumerate(others)):
            continue
        plates.append(f)
'@ -replace "`r`n", "`n"

$new = @'
    reach = [max(f['bbox'][a + 3] for f in faces) - min(f['bbox'][a] for f in faces) for a in others]
    centre = [(min(f['bbox'][a] for f in faces) + max(f['bbox'][a + 3] for f in faces)) / 2 for a in others]

    plates = []
    for f in thin:
        if f['area'] < widest * 0.15:
            continue
        if any((f['bbox'][a + 3] - f['bbox'][a]) < reach[k] * 0.5 for k, a in enumerate(others)):
            continue
        # Threads hug the outer wall; a baffle is concentric with the bore.
        off = sum((((f['bbox'][a] + f['bbox'][a + 3]) / 2 - centre[k]) / (reach[k] or 1.0)) ** 2 for k, a in enumerate(others))
        if off > 0.35 ** 2:
            continue
        plates.append(f)
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$pp = Join-Path $Path 'src\case\parse.py'
$p = ([IO.File]::ReadAllText($pp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($p.Contains('concentric with the bore')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $p.Contains($old)) { throw 'plate filter has drifted' }
    [IO.File]::WriteAllText($pp, $p.Replace($old, $new), $Utf8)
    Write-Host '  off-axis faces rejected' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: reject off-axis faces when inferring baffles"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }