#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
    others = [a for a in range(3) if a != axis]
    widest = max(f['area'] for f in faces) or 1.0
    reach = [max(f['bbox'][a + 3] for f in faces) - min(f['bbox'][a] for f in faces) for a in others]

    plates = []
    for f in faces:
        if f['role'] in ('breech', 'cap', 'baffle'):
            continue
        thick = f['bbox'][axis + 3] - f['bbox'][axis]
        if thick > span * 0.12:
            continue
        mid = (f['bbox'][axis] + f['bbox'][axis + 3]) / 2
        if mid <= lo + span * 0.02 or mid >= hi - span * 0.02:
            continue
        # A plate is a large disc; thread flanks are slivers that fail both tests.
        if f['area'] < widest * 0.15:
            continue
        if any((f['bbox'][a + 3] - f['bbox'][a]) < reach[k] * 0.5 for k, a in enumerate(others)):
            continue
        plates.append(f)
'@ -replace "`r`n", "`n"

$new = @'
    others = [a for a in range(3) if a != axis]

    thin = []
    for f in faces:
        if f['role'] in ('breech', 'cap', 'baffle'):
            continue
        thick = f['bbox'][axis + 3] - f['bbox'][axis]
        if thick > span * 0.12:
            continue
        mid = (f['bbox'][axis] + f['bbox'][axis + 3]) / 2
        if mid <= lo + span * 0.02 or mid >= hi - span * 0.02:
            continue
        thin.append(f)
    if not thin:
        return []

    # Reference size is the largest thin face, not the outer skin.
    widest = max(f['area'] for f in thin) or 1.0
    reach = [max(f['bbox'][a + 3] for f in faces) - min(f['bbox'][a] for f in faces) for a in others]

    plates = []
    for f in thin:
        if f['area'] < widest * 0.15:
            continue
        if any((f['bbox'][a + 3] - f['bbox'][a]) < reach[k] * 0.5 for k, a in enumerate(others)):
            continue
        plates.append(f)
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$pp = Join-Path $Path 'src\case\parse.py'
$p = ([IO.File]::ReadAllText($pp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($p.Contains('not the outer skin')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $p.Contains($old)) { throw 'filter block has drifted' }
    [IO.File]::WriteAllText($pp, $p.Replace($old, $new), $Utf8)
    Write-Host '  reference size is the largest thin face' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: measure baffle candidates against thin faces, not the outer skin"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }