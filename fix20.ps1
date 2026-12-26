#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
async function boot(): Promise<void> {
  const sel = await createBackend({ wsl, allowMock: !app.isPackaged });
  backend = sel.backend;
  win = new BrowserWindow({ width: 1180, height: 840,
    icon: path.join(app.getAppPath(), 'installer', 'barrelcfd-256.png'),
    webPreferences: { preload: fileURLToPath(new URL('./preload.cjs', import.meta.url)), contextIsolation: true } });
  bindWindow(win);
  installMenu(win);

  const state = await readState();
  const installed = await isInstalled();
  if (!installed && (state || app.isPackaged)) {
    await win.loadFile((setScreen('setup'), uiPath('setup.html')));
    if (state?.stage) win.webContents.send('setup:resume', state.stage, state.reboots);
    return;
  }
  await win.loadFile((setScreen('review'), uiPath('review.html')));
}
'@ -replace "`r`n", "`n"

$new = @'
async function boot(): Promise<void> {
  win = new BrowserWindow({ width: 1180, height: 840,
    icon: path.join(app.getAppPath(), 'installer', 'barrelcfd-256.png'),
    webPreferences: { preload: fileURLToPath(new URL('./preload.cjs', import.meta.url)), contextIsolation: true } });
  bindWindow(win);
  installMenu(win);

  try {
    const sel = await createBackend({ wsl, allowMock: !app.isPackaged });
    backend = sel.backend;
  } catch (e) {
    await win.loadFile((setScreen('setup'), uiPath('setup.html')));
    win.webContents.send('setup:error', `No simulation engine yet. ${(e as Error).message}`, 'check');
    return;
  }

  const state = await readState();
  const installed = await isInstalled();
  if (!installed && (state || app.isPackaged)) {
    await win.loadFile((setScreen('setup'), uiPath('setup.html')));
    if (state?.stage) win.webContents.send('setup:resume', state.stage, state.reboots);
    return;
  }
  await win.loadFile((setScreen('review'), uiPath('review.html')));
}
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$mp = Join-Path $Path 'src\ui\main.ts'
$m = ([IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if (-not $m.Contains($old)) { throw 'boot() has drifted from the expected text' }
[IO.File]::WriteAllText($mp, $m.Replace($old, $new), $Utf8)
Write-Host '  boot() opens the window before selecting a backend' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "fix: show setup instead of a crash dialog when no backend is available"
git push
Write-Host "`nApplied, built and pushed. Rebuild with npm run dist." -ForegroundColor Green
}
finally { Pop-Location }