#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {
$mp = Join-Path $Path 'src\ui\main.ts'
$m = [IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)
$old = '`${ex.detail}`' + "`n" + '`${ex.next}`'
$new = '`${ex.detail}`' + '\n' + '`${ex.next}`'
if ($m.Contains($new)) {
    Write-Host '  already fixed' -ForegroundColor DarkGray
} else {
    if (-not $m.Contains($old)) { throw 'detail concat not found' }
    [IO.File]::WriteAllText($mp, $m.Replace($old, $new), $Utf8)
    Write-Host '  newline fixed' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: real newline in setup detail"
git push
}
finally { Pop-Location }