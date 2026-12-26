#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)
$dash = [string][char]0x2014

$old = @'
  try {
    if (await isInstalled()) { await win.loadFile((setScreen('review'), uiPath('review.html'))); return; }

    if (!['rootfs', 'import', 'provision', 'verify', 'done'].includes(stage ?? '')) {
      await saveState('features');
      if (await enableFeatures(p => send(p.stage, p.message, p.percent))) { await bumpReboot(); win.webContents.send('setup:reboot'); return; }
      await saveState('wsl');
      if (await installWsl(p => send(p.stage, p.message, p.percent))) { await bumpReboot(); win.webContents.send('setup:reboot'); return; }
    }

    await saveState('rootfs');
    const rootfs = path.join(app.getPath('userData'), 'rootfs', 'ubuntu-noble.rootfs.tar.gz');
    if (!(await hist.exists(rootfs))) {
      await fetchVerified('https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64-root.tar.xz',
        'https://cloud-images.ubuntu.com/noble/current/SHA256SUMS', rootfs,
        p => send('rootfs', `Downloading - ${Math.round(p.received / 1048576)} MB`, 40));
    }

    await saveState('import');
    await importDistro(rootfs, path.join(app.getPath('userData'), 'wsl'), p => send(p.stage, p.message, p.percent));

    await saveState('provision');
    await provision(p => send(p.stage, p.message, p.percent), await readAsset('provision/provision.sh'));

    await saveState('verify');
    await verify(p => send(p.stage, p.message, p.percent));
    await saveState('done');
    await win.loadFile((setScreen('review'), uiPath('review.html')));
  } catch (e) {
    const err = e as Error & { stage?: string };
    const ex = explain(err.stage ?? 'check', err.message);
    win.webContents.send('setup:error', ex.friendly, err.stage ?? 'check');
  }
'@ -replace "`r`n", "`n"

$new = @'
  try {
    const installed = await isInstalled();

    if (!installed) {
      if (stage !== 'import') {
        await saveState('features');
        if (await enableFeatures(p => send(p.stage, p.message, p.percent))) { await bumpReboot(); win.webContents.send('setup:reboot'); return; }
        await saveState('wsl');
        if (await installWsl(p => send(p.stage, p.message, p.percent))) { await bumpReboot(); win.webContents.send('setup:reboot'); return; }
      }

      await saveState('rootfs');
      const rootfs = path.join(app.getPath('userData'), 'rootfs', 'ubuntu-noble.rootfs.tar.gz');
      if (!(await hist.exists(rootfs))) {
        await fetchVerified('https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64-root.tar.xz',
          'https://cloud-images.ubuntu.com/noble/current/SHA256SUMS', rootfs,
          p => send('rootfs', `Downloading - ${Math.round(p.received / 1048576)} MB`, 40));
      }

      await saveState('import');
      await importDistro(rootfs, path.join(app.getPath('userData'), 'wsl'), p => send(p.stage, p.message, p.percent));
    }

    if (stage !== 'verify' && stage !== 'done') {
      await saveState('provision');
      await provision(p => send(p.stage, p.message, p.percent), await readAsset('provision/provision.sh'));
    }

    if (stage !== 'done') {
      await saveState('verify');
      await verify(p => send(p.stage, p.message, p.percent));
    }

    await saveState('done');
    await win.loadFile((setScreen('review'), uiPath('review.html')));
  } catch (e) {
    const err = e as { message?: string; stage?: string };
    const where = err?.stage ?? '';
    const message = err?.message ?? String(e);
    const ex = where
      ? explain(where, message)
      : { friendly: 'Setup stopped unexpectedly.', detail: message, next: 'Save diagnostics and send them on.' };
    win.webContents.send('setup:error', ex.friendly, where || 'check', `${ex.detail}` + "`n" + `${ex.next}`);
  }
'@ -replace "`r`n", "`n"

$old = $old.Replace('Downloading - ', "Downloading $dash ")
$new = $new.Replace('Downloading - ', "Downloading $dash ")

Push-Location $Path
try {
$wp = [IO.File]::ReadAllText((Join-Path $Path 'src\provision\wsl.ts'), [Text.Encoding]::UTF8)
if (-not $wp.Contains('Retrying the engine image')) { throw 'wsl.ts import fix is missing — rerun fix25' }
Write-Host '  wsl.ts already patched' -ForegroundColor DarkGray

$mp = Join-Path $Path 'src\ui\main.ts'
$m = ([IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if (-not $m.Contains($old)) { throw 'try/catch block still does not match' }
[IO.File]::WriteAllText($mp, $m.Replace($old, $new), $Utf8)
Write-Host '  setup:start replaced' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "fix: stage-aware resume and real error text in setup"
git push
Write-Host "`nApplied, built and pushed. Rebuild with npm run dist." -ForegroundColor Green
}
finally { Pop-Location }