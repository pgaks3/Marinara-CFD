#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

$pp = Join-Path $Path 'src\ui\screens\preview.ts'
$p = [IO.File]::ReadAllText($pp, [Text.Encoding]::UTF8)
$p = $p.Replace(
  '    marker.position.set(c.x, c.y, end === ''front'' ? bounds.max.z : bounds.min.z);',
  '    marker.position.set(end === ''front'' ? bounds.max.x : bounds.min.x, c.y, c.z);')
$p = $p.Replace(
  '    marker.scale.setScalar(Math.max(size.x, size.y) * 0.42);',
  '    marker.scale.setScalar(Math.min(size.y, size.z) * 0.55);')
if (-not $p.Contains('marker.rotation.y')) {
    $p = $p.Replace('  marker.visible = false;', "  marker.visible = false;`n  marker.rotation.y = Math.PI / 2;")
}
[IO.File]::WriteAllText($pp, $p, $Utf8)
Write-Host '  marker follows the x axis' -ForegroundColor DarkGreen

$rp = Join-Path $Path 'src\ui\runHandler.ts'
$r = [IO.File]::ReadAllText($rp, [Text.Encoding]::UTF8)
$anchor = '    const { areas, labels } = zones(spec as unknown as ZoneSource);'
$mesh = @'
    if (!spec.stlPath) throw new Error('no surface for this model - load the file again');
    await deps.backend.exec(['mkdir', '-p', `${deps.backend.caseDir}/constant/triSurface`]);
    const copied = await deps.backend.exec(['cp', deps.backend.translatePath(spec.stlPath), `${deps.backend.caseDir}/constant/triSurface/model.stl`]);
    if (copied.code !== 0) throw new Error(`could not copy the surface: ${copied.stderr.trim()}`);

    deps.send('run:progress', { phase: 'meshing the background', percent: 4 });
    const block = await deps.backend.exec(['blockMesh'], { onStdout: (l) => deps.send('run:log', l) });
    if (block.code !== 0) throw new Error('the background mesh failed - check the dimensions');

    deps.send('run:progress', { phase: 'snapping the surface', percent: 6 });
    const snap = await deps.backend.exec(['snappyHexMesh', '-overwrite'], { onStdout: (l) => deps.send('run:log', l) });
    if (snap.code !== 0) throw new Error('the surface mesh failed - the part may not be closed');

    deps.send('run:progress', { phase: 'checking the mesh', percent: 8 });
    const checked = await deps.backend.exec(['checkMesh'], { onStdout: (l) => deps.send('run:log', l) });
    if (checked.code !== 0) throw new Error('the mesh did not pass checkMesh');

'@ -replace "`r`n", "`n"

if (-not $r.Contains('meshing the background')) {
    if (-not $r.Contains($anchor)) { throw 'zones() call not found' }
    [IO.File]::WriteAllText($rp, $r.Replace($anchor, $mesh + $anchor), $Utf8)
    Write-Host '  mesh pipeline wired' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "feat: mesh the case before the burst"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }