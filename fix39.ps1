#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
    await saveState('done');
    await win.loadFile((setScreen('review'), uiPath('review.html')));
'@ -replace "`r`n", "`n"

$new = @'
    await saveState('done');
    try {
      const sel = await createBackend({ wsl, allowMock: !app.isPackaged });
      backend = sel.backend;
    } catch (e) {
      win.webContents.send('setup:error', 'The engine installed but could not be started.', 'verify', (e as Error).message);
      return;
    }
    await win.loadFile((setScreen('review'), uiPath('review.html')));
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$mp = Join-Path $Path 'src\ui\main.ts'
$m = ([IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($m.Contains('could not be started')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $m.Contains($old)) { throw 'setup completion has drifted' }
    [IO.File]::WriteAllText($mp, $m.Replace($old, $new), $Utf8)
    Write-Host '  backend connects after setup' -ForegroundColor DarkGreen
}

$rp = Join-Path $Path 'src\ui\screens\review.ts'
$r = [IO.File]::ReadAllText($rp, [Text.Encoding]::UTF8)
$anchor = '  st.load(s.baffles, 0.8, s.geometry ?? null);'
if (-not $r.Contains('Preview is not kept')) {
    if (-not $r.Contains($anchor)) { throw 'applyRestore load line not found' }
    $insert = '  preview?.dispose();' + "`n" + '  preview = null;' + "`n" + '  $(''preview'').innerHTML = ''<div style="height:100%;display:grid;place-items:center;color:var(--muted);font-size:11.5px;padding:0 18px;text-align:center">Preview is not kept with a saved run</div>'';' + "`n"
    [IO.File]::WriteAllText($rp, $r.Replace($anchor, $insert + $anchor), $Utf8)
    Write-Host '  restore shows a preview placeholder' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: reconnect after setup, placeholder on restored runs"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }