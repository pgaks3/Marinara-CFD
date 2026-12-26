#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
  } catch (e) {
    const err = e as Error & { stage?: string };
    const ex = explain(err.stage ?? 'check', err.message);
    win.webContents.send('setup:error', ex.friendly, err.stage ?? 'check');
  }
'@ -replace "`r`n", "`n"

$new = @'
  } catch (e) {
    const err = e as { message?: string; stage?: string };
    const stage = err?.stage ?? '';
    const message = err?.message ?? String(e);
    const ex = stage
      ? explain(stage, message)
      : { friendly: 'Setup stopped unexpectedly.', detail: message, next: 'Save diagnostics and send them on.' };
    win.webContents.send('setup:error', ex.friendly, stage || 'check', `${ex.detail}` + "`n" + `${ex.next}`);
  }
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$mp = Join-Path $Path 'src\ui\main.ts'
$m = ([IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if (-not $m.Contains($old)) { throw 'setup catch has drifted' }
[IO.File]::WriteAllText($mp, $m.Replace($old, $new), $Utf8)
Write-Host '  setup catch keeps the message and stage' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "fix: setup catch keeps the real error instead of undefined"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }