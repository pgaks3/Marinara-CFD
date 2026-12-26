#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$fn = @'
def infer_baffles(faces):
    """No baffle names: thin faces across the bore, between the ends, are plates."""
    if len(faces) < 3:
        return []
    axis = max(range(3), key=lambda a: max(f['bbox'][a] for f in faces) - min(f['bbox'][a] for f in faces))
    lo = min(f['bbox'][axis] for f in faces)
    hi = max(f['bbox'][axis + 3] for f in faces)
    span = hi - lo
    if span <= 0:
        return []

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
        if f['area'] < 1.0:
            continue
        plates.append(f)

    plates.sort(key=lambda f: (f['bbox'][axis] + f['bbox'][axis + 3]) / 2)
    for i, f in enumerate(plates, start=1):
        f['role'] = 'baffle'
        f['name'] = 'baffle_%02d' % i
        f['confidence'] = 'low'
    return plates


'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$pp = Join-Path $Path 'src\case\parse.py'
$p = ([IO.File]::ReadAllText($pp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($p.Contains('def infer_baffles')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    $anchor = "    baffles = sorted({f['name'] for f in faces if f['role'] == 'baffle'})"
    if (-not $p.Contains($anchor)) { throw 'baffles line not found' }
    $p = $p.Replace('def main(path):', $fn + 'def main(path):')
    $p = $p.Replace($anchor, "    inferred_baffles = []`n    if not any(f['role'] == 'baffle' for f in faces):`n        inferred_baffles = infer_baffles(faces)`n`n" + $anchor)
    $jsonAnchor = "        'inferredEnds': inferred,"
    $p = $p.Replace($jsonAnchor, $jsonAnchor + "`n        'inferredBaffles': bool(inferred_baffles),")
    [IO.File]::WriteAllText($pp, $p, $Utf8)
    Write-Host '  parse.py infers baffles' -ForegroundColor DarkGreen
}

$tp = Join-Path $Path 'src\case\parse.ts'
$t = [IO.File]::ReadAllText($tp, [Text.Encoding]::UTF8)
if (-not $t.Contains('inferredBaffles')) {
    $noteAnchor = "  if (raw.inferredEnds) notes.push("
    if (-not $t.Contains($noteAnchor)) { throw 'inferredEnds note not found' }
    $t = $t.Replace($noteAnchor, "  if (raw.inferredBaffles) notes.push('baffles were guessed from thin faces - check each one');`n" + $noteAnchor)
    [IO.File]::WriteAllText($tp, $t, $Utf8)
    Write-Host '  parse.ts notes the guess' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "feat: infer baffles from thin faces when unnamed"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }