#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
      const which = await this.capture([
        this.exe, '-d', this.cfg.distro, '-u', this.cfg.user, '--',
        'bash', '-c', 'command -v rhoCentralFoam && command -v snappyHexMesh',
      ]);
'@ -replace "`r`n", "`n"

$new = @'
      // Non-interactive bash skips ~/.bashrc, so the environment is sourced here.
      const which = await this.capture([
        this.exe, '-d', this.cfg.distro, '-u', this.cfg.user, '--',
        'bash', '-c', `source ${this.cfg.openfoamBashrc} >/dev/null 2>&1 && command -v rhoCentralFoam && command -v snappyHexMesh`,
      ]);
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$wp = Join-Path $Path 'src\backend\wsl.ts'
$w = ([IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($w.Contains('skips ~/.bashrc')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $w.Contains($old)) { throw 'probe has drifted' }
    [IO.File]::WriteAllText($wp, $w.Replace($old, $new), $Utf8)
    Write-Host '  probe sources the OpenFOAM environment' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: source OpenFOAM when probing the distro"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }