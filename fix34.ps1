#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
  const script = [
    'source /usr/lib/openfoam/openfoam2406/etc/bashrc',
'@ -replace "`r`n", "`n"

$new = @'
  const schemes = [
    'FoamFile { version 2.0; format ascii; class dictionary; object fvSchemes; }',
    'ddtSchemes { default steadyState; }',
    'gradSchemes { default Gauss linear; }',
    'divSchemes { default none; }',
    'laplacianSchemes { default Gauss linear corrected; }',
    'interpolationSchemes { default linear; }',
    'snGradSchemes { default corrected; }',
  ].join('\n');

  const solution = [
    'FoamFile { version 2.0; format ascii; class dictionary; object fvSolution; }',
    'solvers { }',
  ].join('\n');

  const script = [
    'source /usr/lib/openfoam/openfoam2406/etc/bashrc',
'@ -replace "`r`n", "`n"

$oldHeredoc = @'
    `cat > system/controlDict <<'EOF'`,
    control,
    'EOF',
'@ -replace "`r`n", "`n"

$newHeredoc = @'
    `cat > system/controlDict <<'EOF'`,
    control,
    'EOF',
    `cat > system/fvSchemes <<'EOF'`,
    schemes,
    'EOF',
    `cat > system/fvSolution <<'EOF'`,
    solution,
    'EOF',
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$ip = Join-Path $Path 'src\provision\index.ts'
$i = ([IO.File]::ReadAllText($ip, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($i.Contains('object fvSchemes')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $i.Contains($old)) { throw 'script head has drifted' }
    if (-not $i.Contains($oldHeredoc)) { throw 'controlDict heredoc has drifted' }
    $i = $i.Replace($old, $new)
    $i = $i.Replace($oldHeredoc, $newHeredoc)
    [IO.File]::WriteAllText($ip, $i, $Utf8)
    Write-Host '  fvSchemes and fvSolution added' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: give the verification case scheme and solution dictionaries"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }