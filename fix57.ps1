#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {
$wp = Join-Path $Path 'src\case\writer.ts'
$w = [IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)
$old = ".split('\\n').join('\\n')"
$new = ".split('\\n').join('\n')"
if (-not $w.Contains($old)) { throw 'join expression not found' }
[IO.File]::WriteAllText($wp, $w.Replace($old, $new), $Utf8)
Write-Host '  snappy dictionary joins with real newlines' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: write the snappy dictionary with real newlines"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }