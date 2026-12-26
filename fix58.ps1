#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {
$wp = Join-Path $Path 'src\case\writer.ts'
$w = [IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)

$f1 = "'system/snappyHexMeshDict', `"castellatedMesh"
$r1 = "'system/snappyHexMeshDict', [header('dictionary', 'snappyHexMeshDict'), `"castellatedMesh"
if (-not $w.Contains($f1)) { throw 'snappy write call not found' }
$w = $w.Replace($f1, $r1)

$f2 = '".split(''\\n'').join(''\n''));'
$r2 = '".split(''\\n'').join(''\n'')].join(''\n''));'
if (-not $w.Contains($f2)) { throw 'snappy write tail not found' }
$w = $w.Replace($f2, $r2)

[IO.File]::WriteAllText($wp, $w, $Utf8)
Write-Host '  snappy dictionary gets a header' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: header on the snappy dictionary"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }