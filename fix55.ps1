#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
  translatePath(hostPath: string): string {
    const m = /^([A-Za-z]):[\\/](.*)$/.exec(hostPath);
    if (!m) throw new Error(`not a Windows absolute path: ${hostPath}`);
    return `/mnt/${m[1]!.toLowerCase()}/${m[2]!.replace(/\\/g, '/')}`;
  }
'@ -replace "`r`n", "`n"

$new = @'
  translatePath(hostPath: string): string {
    // Paths handed back by toHostPath are UNC; map those before drive letters.
    const unc = /^\\\\wsl\$\\[^\\]+\\(.*)$/.exec(hostPath);
    if (unc) return '/' + unc[1]!.replace(/\\/g, '/');
    const m = /^([A-Za-z]):[\\/](.*)$/.exec(hostPath);
    if (!m) throw new Error(`not a Windows absolute path: ${hostPath}`);
    return `/mnt/${m[1]!.toLowerCase()}/${m[2]!.replace(/\\/g, '/')}`;
  }
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$wp = Join-Path $Path 'src\backend\wsl.ts'
$w = ([IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($w.Contains('handed back by toHostPath')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $w.Contains($old)) { throw 'translatePath has drifted' }
    [IO.File]::WriteAllText($wp, $w.Replace($old, $new), $Utf8)
    Write-Host '  UNC paths translate' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: translate wsl UNC paths back into the distro"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }