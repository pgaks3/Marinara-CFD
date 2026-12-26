#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
  const script = [
    'source /usr/lib/openfoam/openfoam2406/etc/bashrc',
    'cd /home/cfd',
    'rm -rf verify && mkdir -p verify/constant/polyMesh && cd verify',
    `cat > constant/polyMesh/blockMeshDict <<'EOF'`,
    dict,
    'EOF',
    'blockMesh > log.blockMesh 2>&1 || { tail -25 log.blockMesh; exit 3; }',
'@ -replace "`r`n", "`n"

$new = @'
  const control = [
    'FoamFile { version 2.0; format ascii; class dictionary; object controlDict; }',
    'application icoFoam;',
    'startFrom startTime;',
    'startTime 0;',
    'endTime 1;',
    'deltaT 0.001;',
    'writeControl timeStep;',
    'writeInterval 1;',
  ].join('\n');

  const script = [
    'source /usr/lib/openfoam/openfoam2406/etc/bashrc',
    'cd /home/cfd',
    'rm -rf verify && mkdir -p verify/constant/polyMesh verify/system && cd verify',
    `cat > constant/polyMesh/blockMeshDict <<'EOF'`,
    dict,
    'EOF',
    `cat > system/controlDict <<'EOF'`,
    control,
    'EOF',
    'blockMesh > log.blockMesh 2>&1 || { tail -25 log.blockMesh; exit 3; }',
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$ip = Join-Path $Path 'src\provision\index.ts'
$i = ([IO.File]::ReadAllText($ip, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($i.Contains('object controlDict')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $i.Contains($old)) { throw 'verify script has drifted' }
    [IO.File]::WriteAllText($ip, $i.Replace($old, $new), $Utf8)
    Write-Host '  controlDict added to the test case' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: give the verification case a controlDict"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }