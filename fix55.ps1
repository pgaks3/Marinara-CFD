#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {
$wp = Join-Path $Path 'src\case\writer.ts'
$w = [IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)

$oldOpen = "    'boundary',`n    '{',"
$newOpen = "    'boundary',`n    '(',"
if (-not $w.Contains($oldOpen)) { throw 'boundary opener not found' }
$w = $w.Replace($oldOpen, $newOpen)

$oldClose = "    '  walls { type wall; faces ( (0 1 2 3) (4 7 6 5) (0 4 5 1) (3 2 6 7) ); }',`n    '}',"
$newClose = "    '  walls { type wall; faces ( (0 1 2 3) (4 7 6 5) (0 4 5 1) (3 2 6 7) ); }',`n    ');',"
if (-not $w.Contains($oldClose)) { throw 'boundary closer not found' }
$w = $w.Replace($oldClose, $newClose)

[IO.File]::WriteAllText($wp, $w, $Utf8)
Write-Host '  boundary is a patch list' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: write the blockMesh boundary as a patch list"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }