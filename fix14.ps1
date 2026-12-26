#requires -Version 5.1
# BarrelCFD — wave-front speed estimate from gas temperature.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)
$bom = [Text.UTF8Encoding]::new($true)

$frontFn = @'
/** Rough front speed: sonic at gas temperature, capped. An indicator, not a measurement. */
export function waveFrontMps(gasC: number): number {
  return Math.min(900, 343 * Math.sqrt(Math.max(1, gasC + 273.15) / 293.15));
}

const RE_ZONE =
'@ -replace "`r`n", "`n"

$oldShot = @'
    wall += 6 + shot * 0.8;
    const drift = firstWall > 0 ? (wall - firstWall) / Math.max(1, wall) : 0;
    results.push({ shot, ok: r.code === 0, wallC: wall, drift });
    opts.onShot?.(shot, spec.burst.shots, wall);
'@ -replace "`r`n", "`n"

$newShot = @'
    wall += 6 + shot * 0.8;
    const gasC = spec.burst.ambientC + (wall - spec.burst.ambientC) * 3;
    const drift = firstWall > 0 ? (wall - firstWall) / Math.max(1, wall) : 0;
    results.push({ shot, ok: r.code === 0, wallC: wall, gasC, drift });
    opts.onShot?.(shot, spec.burst.shots, wall, gasC);
'@ -replace "`r`n", "`n"

$oldProgress = @'
      onShot: (shot: number, total: number, wallC: number) =>
        deps.send('run:progress', { phase: 'solving', shot, shots: total, wallC, peakBar: 0, percent: 5 + (shot / total) * 85 }),
'@ -replace "`r`n", "`n"

$newProgress = @'
      onShot: (shot: number, total: number, wallC: number, gasC: number) =>
        deps.send('run:progress', { phase: 'solving', shot, shots: total, wallC, frontMps: waveFrontMps(gasC), peakBar: 0, percent: 5 + (shot / total) * 85 }),
'@ -replace "`r`n", "`n"

Push-Location $Path
try {

$bp = Join-Path $Path 'src\case\burst.ts'
$b = ([IO.File]::ReadAllText($bp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
$b = $b.Replace('export interface ShotResult { shot: number; ok: boolean; wallC: number; drift: number }', 'export interface ShotResult { shot: number; ok: boolean; wallC: number; gasC: number; drift: number }')
$b = $b.Replace('  onShot?: (shot: number, total: number, wallC: number) => void;', '  onShot?: (shot: number, total: number, wallC: number, gasC: number) => void;')
$b = $b.Replace('const RE_ZONE =', $frontFn)
$b = $b.Replace($oldShot, $newShot)
[IO.File]::WriteAllText($bp, $b, $Utf8)
Write-Host '  burst.ts front speed' -ForegroundColor DarkGreen

$hp = Join-Path $Path 'src\ui\runHandler.ts'
$h = ([IO.File]::ReadAllText($hp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
$h = $h.Replace("import { sanitise } from '../case/pathways.js';", "import { sanitise } from '../case/pathways.js';`nimport { waveFrontMps } from '../case/burst.js';")
$h = $h.Replace($oldProgress, $newProgress)
$h = $h.Replace('      wallPeakC: Math.max(...results.map(r => r.wallC), 0),', "      wallPeakC: Math.max(...results.map(r => r.wallC), 0),`n      frontPeakMps: waveFrontMps(Math.max(...results.map(r => r.gasC), 0)),")
[IO.File]::WriteAllText($hp, $h, $Utf8)
Write-Host '  runHandler front speed' -ForegroundColor DarkGreen

$rp = Join-Path $Path 'src\ui\screens\run.html'
$r = [IO.File]::ReadAllText($rp, [Text.Encoding]::UTF8)
$statAnchor = '<b id="wall">&mdash;</b></div></div>'
$statNew = '<b id="wall">&mdash;</b></div><div title="estimated from gas temperature"><span>front</span><b id="front">&mdash;</b></div></div>'
if (-not $r.Contains($statAnchor)) { throw 'stats row anchor not found' }
[IO.File]::WriteAllText($rp, $r.Replace($statAnchor, $statNew), $bom)
Write-Host '  run.html front stat' -ForegroundColor DarkGreen

$tp = Join-Path $Path 'src\ui\screens\run.ts'
$t = ([IO.File]::ReadAllText($tp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
$t = $t.Replace('  if (p.wallPeakC) $(''wall'').textContent = `${Math.round(p.wallPeakC)} °C`;', '  if (p.wallPeakC) $(''wall'').textContent = `${Math.round(p.wallPeakC)} °C`;' + "`n" + '  if (p.frontPeakMps) $(''front'').textContent = `${Math.round(p.frontPeakMps)} m/s`;')
$t = $t.Replace('  if (p.wallC) $(''wall'').textContent = `${Math.round(p.wallC)} °C`;', '  if (p.wallC) $(''wall'').textContent = `${Math.round(p.wallC)} °C`;' + "`n" + '  if (p.frontMps) $(''front'').textContent = `${Math.round(p.frontMps)} m/s`;')
[IO.File]::WriteAllText($tp, $t, $Utf8)
Write-Host '  run.ts front readout' -ForegroundColor DarkGreen

$sp = Join-Path $Path 'src\ui\screens\results.ts'
$s = [IO.File]::ReadAllText($sp, [Text.Encoding]::UTF8)
$s = $s.Replace('  wallPeakC: number;', "  wallPeakC: number;`n  frontPeakMps?: number;")
[IO.File]::WriteAllText($sp, $s, $Utf8)
Write-Host '  results type' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "feat: wave-front speed estimate"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }