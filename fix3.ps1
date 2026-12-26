#requires -Version 5.1
# BarrelCFD — restore the whole form, encode screens as UTF-8 with BOM.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

$rel = 'src/ui/screens/review.ts'
$full = Join-Path $Path $rel
$text = [IO.File]::ReadAllText($full)
$text = $text -replace "`r`n", "`n"

$find = @'
function applyRestore(s: any): void {
  if (!s?.baffles) return;
  $('fname').textContent = s.modelName ?? '';
  $('fname').dataset.path = s.modelPath ?? '';
  if (s.geometry) {
    $('barrelMm').value = String(Math.round(s.geometry.barrelLengthMm));
    $('chamberMm').value = String(Math.round(s.geometry.chamberLengthMm));
    $('portRowMm').value = String(Math.round(s.geometry.portRowMm));
    $('wallMm').value = String(s.geometry.wallMm);
  }
  end = 'front';
  $('endFront').classList.add('on');
  $('endRear').classList.remove('on');
  st.load(s.baffles, 0.8, s.geometry ?? null);
  render();
}
'@

$with = @'
function applyRestore(s: any): void {
  if (!s?.baffles) return;
  const set = (id: string, v: string) => { const el = document.getElementById(id); if (el) el.value = v; };
  $('fname').textContent = s.modelName ?? '';
  $('fname').dataset.path = s.modelPath ?? '';
  if (s.geometry) {
    set('barrelMm', String(Math.round(s.geometry.barrelLengthMm)));
    set('chamberMm', String(Math.round(s.geometry.chamberLengthMm)));
    set('portRowMm', String(Math.round(s.geometry.portRowMm)));
    set('wallMm', String(s.geometry.wallMm));
    if (s.geometry.twistIn) set('twistIn', String(s.geometry.twistIn));
  }
  set('type', s.type ?? 'integral');
  set('cart', s.cartridge ?? '');
  set('mat', s.material ?? 'pacf');
  set('detail', s.detail ?? 'standard');
  set('shots', String(s.shots ?? 10));
  set('insert', s.insert ?? '');
  set('brake', s.brake ?? '');
  set('orient', s.orientation ?? 'flat');
  set('rpm', String(s.burst?.roundsPerMinute ?? 60));
  end = s.ends?.outlet === 'breech' ? 'rear' : 'front';
  $('endFront').classList.toggle('on', end === 'front');
  $('endRear').classList.toggle('on', end === 'rear');
  st.load(s.baffles, 0.8, s.geometry ?? null);
  render();
}
'@

if ($text.Contains("set('cart'")) {
    Write-Host '  review.ts already restores the form' -ForegroundColor DarkGray
} else {
    $find = ($find -replace "`r`n", "`n").TrimEnd()
    $with = ($with -replace "`r`n", "`n").TrimEnd()
    if (-not $text.Contains($find)) { throw 'applyRestore block not found — review.ts has drifted' }
    [IO.File]::WriteAllText($full, $text.Replace($find, $with), $Utf8)
    Write-Host '  patched review.ts' -ForegroundColor DarkGreen
}

Get-ChildItem 'src\ui\screens\*.html' | ForEach-Object {
    $t = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
    [IO.File]::WriteAllText($_.FullName, $t, [Text.UTF8Encoding]::new($true))
}
Write-Host '  screens re-encoded as UTF-8 with BOM' -ForegroundColor DarkGreen

Write-Host "`nBuilding..." -ForegroundColor Cyan
npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "fix: restore full form state on back, encode screens as UTF-8"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }