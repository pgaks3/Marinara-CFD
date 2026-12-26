#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$oldInstalled = @'
export async function isInstalled(): Promise<boolean> {
  return new Promise((resolve) => {
    const p = spawn('wsl.exe', ['-l', '-q'], { windowsHide: true });
    let out = '';
    p.stdout.on('data', d => { out += d; });
    p.on('error', () => resolve(false));
    p.on('close', () => resolve(out.split('\n').map(s => s.trim()).includes(DISTRO)));
  });
}
'@ -replace "`r`n", "`n"

$newInstalled = @'
export async function isInstalled(): Promise<boolean> {
  return new Promise((resolve) => {
    const p = spawn('wsl.exe', ['-l', '-q'], { windowsHide: true });
    let out = '';
    p.stdout.on('data', d => { out += d; });
    p.on('error', () => resolve(false));
    // wsl.exe writes UTF-16LE; the NULs survive a utf8 read and break comparison.
    p.on('close', () => {
      const names = out.replace(/\u0000/g, '').split(/\r?\n/).map(s => s.trim()).filter(Boolean);
      resolve(names.includes(DISTRO));
    });
  });
}
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$pp = Join-Path $Path 'src\provision\wsl.ts'
$p = [IO.File]::ReadAllText($pp, [Text.Encoding]::UTF8)
if ($p.Contains('the NULs survive')) {
    Write-Host '  provision/wsl.ts already decodes' -ForegroundColor DarkGray
} else {
    if (-not $p.Contains($oldInstalled)) { throw 'isInstalled has drifted' }
    [IO.File]::WriteAllText($pp, $p.Replace($oldInstalled, $newInstalled), $Utf8)
    Write-Host '  isInstalled decodes UTF-16' -ForegroundColor DarkGreen
}

$bp = Join-Path $Path 'src\backend\wsl.ts'
$b = [IO.File]::ReadAllText($bp, [Text.Encoding]::UTF8)
$oldLine = '      const distros = list.stdout.split(/\r?\n/).map(s => s.trim()).filter(Boolean);'
$newLine = '      const distros = list.stdout.replace(/\u0000/g, '''').split(/\r?\n/).map(s => s.trim()).filter(Boolean);'
if ($b.Contains($oldLine)) {
    [IO.File]::WriteAllText($bp, $b.Replace($oldLine, $newLine), $Utf8)
    Write-Host '  backend probe decodes UTF-16' -ForegroundColor DarkGreen
}

$sp = Join-Path $Path 'src\ui\screens\setup.ts'
$s = [IO.File]::ReadAllText($sp, [Text.Encoding]::UTF8)
$goOld = '  $(''go'').classList.add(''hid'');'
$goNew = '  $(''go'').classList.add(''hid'');' + "`n" + '  steps.forEach((el) => { el.className = ''''; });'
if (-not $s.Contains('steps.forEach((el)')) {
    if (-not $s.Contains($goOld)) { throw 'start handler has drifted' }
    [IO.File]::WriteAllText($sp, $s.Replace($goOld, $goNew), $Utf8)
    Write-Host '  Start clears stale step marks' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "fix: decode UTF-16 from wsl -l, clear stale setup steps"
git push
Write-Host "`nApplied, built and pushed. Rebuild with npm run dist." -ForegroundColor Green
}
finally { Pop-Location }