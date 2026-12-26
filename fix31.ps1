#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$old = '`${ex.detail}` + "`n" + `${ex.next}`'
$new = '`${ex.detail}` + "\n" + `${ex.next}`'
Push-Location 'D:\dev\barrelcfd'
try {
    $mp = 'src\ui\main.ts'
    $m = [IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)
    if ($m.Contains($old)) {
        [IO.File]::WriteAllText($mp, $m.Replace($old, $new), [Text.UTF8Encoding]::new($false))
        Write-Host 'newline fixed' -ForegroundColor DarkGreen
    } else {
        Write-Host 'already fixed or drifted' -ForegroundColor Yellow
    }
}
finally { Pop-Location }