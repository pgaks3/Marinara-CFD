#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$fn = @'
def infer_ends(faces):
    """No usable names: the extreme faces of the longest axis are the ends."""
    if len(faces) < 2:
        return False
    axis = max(range(3), key=lambda a: max(f['bbox'][a] for f in faces) - min(f['bbox'][a] for f in faces))
    lo = min(faces, key=lambda f: f['bbox'][axis])
    hi = max(faces, key=lambda f: f['bbox'][axis + 3])
    if lo['role'] == 'unknown':
        lo['role'] = 'breech'
        lo['confidence'] = 'low'
    if hi['role'] == 'unknown':
        hi['role'] = 'cap'
        hi['confidence'] = 'low'
    return True


'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$pp = Join-Path $Path 'src\case\parse.py'
$p = ([IO.File]::ReadAllText($pp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($p.Contains('def infer_ends')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $p.Contains('def main(path):')) { throw 'main() not found' }
    $p = $p.Replace('def main(path):', $fn + 'def main(path):')

    $anchor = "    length = max("
    if (-not $p.Contains($anchor)) { throw 'length line not found' }
    $p = $p.Replace($anchor, "    inferred = False`n    if not any(f['role'] == 'breech' for f in faces) or not any(f['role'] == 'cap' for f in faces):`n        inferred = infer_ends(faces)`n`n" + $anchor)

    $jsonAnchor = "        'hasCap': any(f['role'] == 'cap' for f in faces),"
    if (-not $p.Contains($jsonAnchor)) { throw 'hasCap line not found' }
    $p = $p.Replace($jsonAnchor, "        'inferredEnds': inferred,`n" + $jsonAnchor)

    [IO.File]::WriteAllText($pp, $p, $Utf8)
    Write-Host '  parse.py infers ends' -ForegroundColor DarkGreen
}

$tp = Join-Path $Path 'src\case\parse.ts'
$t = [IO.File]::ReadAllText($tp, [Text.Encoding]::UTF8)
$noteAnchor = '  if (raw.unnamedFaces) notes.push('
if (-not $t.Contains('inferredEnds')) {
    if (-not $t.Contains($noteAnchor)) { throw 'note line not found' }
    $t = $t.Replace($noteAnchor, "  if (raw.inferredEnds) notes.push('the ends were guessed from the extremes - check the direction');`n" + $noteAnchor)
    [IO.File]::WriteAllText($tp, $t, $Utf8)
    Write-Host '  parse.ts notes the guess' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "feat: infer case ends when face names are absent"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }