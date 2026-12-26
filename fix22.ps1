#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

$wp = Join-Path $Path 'src\provision\wsl.ts'
$w = [IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)

$oldInstall = @'
/** Returns true when Windows needs a restart. */
export async function installWsl(on: (s: Step) => void): Promise<boolean> {
  on({ stage: 'wsl', message: 'Installing the Linux layer', percent: 12 });
  const code = await run('wsl.exe', ['--install', '--no-distribution']);
  if (code === 3010 || code === 1) {
    on({ stage: 'wsl', message: 'Restart needed to finish installing WSL', percent: 15 });
    return true;
  }
  return false;
}
'@ -replace "`r`n", "`n"

$newInstall = @'
/** WSL answers --status when it is already present, so exit 1 is not always a reboot. */
export async function wslPresent(): Promise<boolean> {
  return new Promise((resolve) => {
    const p = spawn('wsl.exe', ['--status'], { windowsHide: true });
    p.on('error', () => resolve(false));
    p.on('close', (code) => resolve(code === 0));
  });
}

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

if (-not $w.Contains($oldInstall)) { throw 'installWsl has drifted' }
[IO.File]::WriteAllText($wp, $w.Replace($oldInstall, $newInstall), $Utf8)
Write-Host '  wsl.ts distinguishes already-installed from reboot' -ForegroundColor DarkGreen

$mp = Join-Path $Path 'src\ui\main.ts'
$m = ([IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"

$oldHead = @'
  const stage = (await readState())?.stage;
  const reboots = await bumpReboot();
  if (reboots > MAX_REBOOTS) {
    const e = explain(stage ?? 'features', `gave up after ${reboots} restarts`);
'@ -replace "`r`n", "`n"
$newHead = @'
  const state = await readState();
  const stage = state?.stage;
  const reboots = state?.reboots ?? 0;
  if (reboots > MAX_REBOOTS) {
    const e = explain(stage ?? 'features', `gave up after ${reboots} restarts`);
'@ -replace "`r`n", "`n"
if (-not $m.Contains($oldHead)) { throw 'setup:start head has drifted' }
$m = $m.Replace($oldHead, $newHead)

$m = $m.Replace(
  "      if (await enableFeatures(p => send(p.stage, p.message, p.percent))) { win.webContents.send('setup:reboot'); return; }",
  "      if (await enableFeatures(p => send(p.stage, p.message, p.percent))) { await bumpReboot(); win.webContents.send('setup:reboot'); return; }")
$m = $m.Replace(
  "      if (await installWsl(p => send(p.stage, p.message, p.percent))) { win.webContents.send('setup:reboot'); return; }",
  "      if (await installWsl(p => send(p.stage, p.message, p.percent))) { await bumpReboot(); win.webContents.send('setup:reboot'); return; }")

[IO.File]::WriteAllText($mp, $m, $Utf8)
Write-Host '  reboot budget only counts real restarts' -ForegroundColor DarkGreen

$sp = Join-Path $Path 'src\ui\screens\setup.ts'
$s = [IO.File]::ReadAllText($sp, [Text.Encoding]::UTF8)
$s = $s.Replace('  $(''go'').dataset.mode = ''reboot'';', '  $(''go'').dataset.mode = ''reboot'';' + "`n" + '  $(''fail'').classList.add(''hid'');' + "`n" + '  $(''details'').value = '''';')
[IO.File]::WriteAllText($sp, $s, $Utf8)
Write-Host '  reboot screen clears the stale error' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "fix: only request a reboot when WSL is genuinely absent, count restarts correctly"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }