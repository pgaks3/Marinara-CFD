#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
  if (r.code !== 0) {
    const err = new Error(`wsl --import failed (${r.code}): ${r.out.trim().slice(-300)}`) as Error & { stage?: string };
    err.stage = 'import';
    throw err;
  }
'@ -replace "`r`n", "`n"

$new = @'
  if (r.code !== 0 && /ALREADY_EXISTS/i.test(r.out)) {
    // A registered distro whose disk went missing: drop it and try once more.
    await run('wsl.exe', ['--unregister', DISTRO]);
    r = await attempt();
  }
  if (r.code !== 0) {
    const err = new Error(`wsl --import failed (${r.code}): ${r.out.trim().slice(-300)}`) as Error & { stage?: string };
    err.stage = 'import';
    throw err;
  }
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$wp = Join-Path $Path 'src\provision\wsl.ts'
$w = ([IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($w.Contains('drop it and try once more')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $w.Contains($old)) { throw 'import failure block has drifted' }
    [IO.File]::WriteAllText($wp, $w.Replace($old, $new), $Utf8)
    Write-Host '  import recovers from a stale registration' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: unregister and retry when the distro name is already taken"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }