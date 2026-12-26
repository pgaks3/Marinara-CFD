#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
  const script = [
    'source /usr/lib/openfoam/openfoam2406/etc/bashrc',
    'cd /home/cfd',
    'rm -rf verify && mkdir -p verify && cd verify',
    'blockMesh -blockMesh >/dev/null 2>&1 || exit 3',
    'checkMesh >/dev/null 2>&1 || exit 4',
    'echo ok',
  ].join('\n');
'@ -replace "`r`n", "`n"

$new = @'
  // blockMesh needs a dictionary; a stock 10 mm cube proves the toolchain end to end.
  const dict = [
    'FoamFile { version 2.0; format ascii; class dictionary; object blockMeshDict; }',
    'vertices ( (-0.01 -0.01 -0.01) (0.01 -0.01 -0.01) (0.01 0.01 -0.01) (-0.01 0.01 -0.01)',
    '           (-0.01 -0.01 0.01) (0.01 -0.01 0.01) (0.01 0.01 0.01) (-0.01 0.01 0.01) );',
    'blocks ( hex (0 1 2 3 4 5 6 7) (10 10 10) simpleGrading (1 1 1) );',
    'boundary ( walls { type wall; faces ( (0 3 2 1) (4 5 6 7) (0 1 5 4) (2 3 7 6) (1 2 6 5) (0 4 7 3) ); } );',
  ].join('\n');

  const script = [
    'source /usr/lib/openfoam/openfoam2406/etc/bashrc',
    'cd /home/cfd',
    'rm -rf verify && mkdir -p verify/constant/polyMesh && cd verify',
    `cat > constant/polyMesh/blockMeshDict <<'EOF'`,
    dict,
    'EOF',
    'blockMesh >/dev/null 2>&1 || exit 3',
    'checkMesh >/dev/null 2>&1 || exit 4',
    'echo ok',
  ].join('\n');
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$ip = Join-Path $Path 'src\provision\index.ts'
$i = ([IO.File]::ReadAllText($ip, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($i.Contains('proves the toolchain')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $i.Contains($old)) { throw 'verify script has drifted' }
    [IO.File]::WriteAllText($ip, $i.Replace($old, $new), $Utf8)
    Write-Host '  verify meshes a stock block' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: give the verification shot a blockMesh dictionary"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }