#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

$wp = Join-Path $Path 'src\provision\wsl.ts'
$w = [IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)
$oldBody = @'
/** Returns true when Windows needs a restart. */
export async function installWsl(on: (s: Step) => void): Promise<boolean> {
  on({ stage: 'wsl', message: 'Installing the Linux layer', percent: 12 });
  const code = await run('wsl.exe', ['--install', '--no-distribution']);
  if (code === 3010) {
    on({ stage: 'wsl', message: 'Restart needed to finish installing WSL', percent: 15 });
    return true;
  }
  if (code === 1 && !(await wslPresent())) {
    on({ stage: 'wsl', message: 'Restart needed to finish installing WSL', percent: 15 });
    return true;
  }
  return false;
}
'@ -replace "`r`n", "`n"
$newBody = @'
/**
 * Only 3010 is a real restart signal. wsl --install exits 1 both when a reboot
 * is needed and when WSL is already present, and --status is unreliable with no
 * distro registered, so a failure here is not fatal: import reports properly.
 */
export async function installWsl(on: (s: Step) => void): Promise<boolean> {
  on({ stage: 'wsl', message: 'Installing the Linux layer', percent: 12 });
  const code = await run('wsl.exe', ['--install', '--no-distribution']);
  if (code === 3010) {
    on({ stage: 'wsl', message: 'Restart needed to finish installing WSL', percent: 15 });
    return true;
  }
  return false;
}
'@ -replace "`r`n", "`n"
if (-not $w.Contains($oldBody)) { throw 'installWsl has drifted' }
[IO.File]::WriteAllText($wp, $w.Replace($oldBody, $newBody), $Utf8)
Write-Host '  wsl.ts: only 3010 requests a restart' -ForegroundColor DarkGreen

$sp = Join-Path $Path 'src\ui\screens\setup.ts'
$s = [IO.File]::ReadAllText($sp, [Text.Encoding]::UTF8)
$marker = '$(''retry'').classList.add(''hid'');'
if (-not $s.Contains($marker)) {
    $failLine = '$(''fail'').classList.add(''hid'');'
    $s = $s.Replace($failLine, $failLine + "`n" + $marker)
    [IO.File]::WriteAllText($sp, $s, $Utf8)
    Write-Host '  reboot screen hides Try again' -ForegroundColor DarkGreen
}

$state = Join-Path $env:APPDATA 'barrelcfd\setup.json'
if (Test-Path $state) { Remove-Item $state -Force; Write-Host '  cleared setup.json' -ForegroundColor DarkGreen }

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "fix: treat only 3010 as a restart signal for WSL"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }