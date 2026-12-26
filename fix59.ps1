#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {
$wp = Join-Path $Path 'src\case\writer.ts'
$w = [IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)
$w = $w.Replace('locationInMesh 0 0 0;', 'locationInMesh (0 0 0);')
[IO.File]::WriteAllText($wp, $w, $Utf8)
Write-Host '  locationInMesh parenthesised' -ForegroundColor DarkGreen

$pp = Join-Path $Path 'src\case\parse.py'
$p = [IO.File]::ReadAllText($pp, [Text.Encoding]::UTF8)
$anchor = "    gmsh.model.occ.translate(cut, shift[0], shift[1], shift[2])`n    gmsh.model.occ.synchronize()"
if (-not $p.Contains($anchor)) { throw 'translate block not found' }
if (-not $p.Contains('dilate')) {
    $insert = $anchor + "`n`n    # CAD is in mm; OpenFOAM works in metres.`n    gmsh.model.occ.dilate(cut, 0.0, 0.0, 0.0, 0.001, 0.001, 0.001)`n    gmsh.model.occ.synchronize()"
    [IO.File]::WriteAllText($pp, $p.Replace($anchor, $insert), $Utf8)
    Write-Host '  surface scaled to metres' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: write the surface in metres, parenthesise locationInMesh"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }