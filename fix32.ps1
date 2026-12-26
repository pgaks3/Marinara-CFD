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
    'blockMesh >/dev/null 2>&1 || exit 3',
    'checkMesh >/dev/null 2>&1 || exit 4',
    'echo ok',
  ].join('\n');

  await new Promise<void>((resolve, reject) => {
    const p = spawn('wsl.exe', ['-d', DISTRO, '-u', 'cfd', '--', 'bash', '-s'], { windowsHide: true });
    p.stdin.end(script);
    p.on('error', e => reject(new ProvisionError(e.message, 'verify')));
    p.on('close', code => (code === 0 ? resolve() : reject(new ProvisionError(`test shot failed (${code})`, 'verify'))));
  });
'@ -replace "`r`n", "`n"

$new = @'
  const script = [
    'source /usr/lib/openfoam/openfoam2406/etc/bashrc',
    'cd /home/cfd',
    'rm -rf verify && mkdir -p verify/constant/polyMesh && cd verify',
    `cat > constant/polyMesh/blockMeshDict <<'EOF'`,
    dict,
    'EOF',
    'blockMesh > log.blockMesh 2>&1 || { tail -25 log.blockMesh; exit 3; }',
    'checkMesh > log.checkMesh 2>&1 || { tail -25 log.checkMesh; exit 4; }',
    'echo ok',
  ].join('\n');

  await new Promise<void>((resolve, reject) => {
    const p = spawn('wsl.exe', ['-d', DISTRO, '-u', 'cfd', '--', 'bash', '-s'], { windowsHide: true });
    let out = '';
    p.stdout.on('data', d => { out += d; });
    p.stderr.on('data', d => { out += d; });
    p.stdin.end(script);
    p.on('error', e => reject(new ProvisionError(e.message, 'verify')));
    p.on('close', code => {
      if (code === 0) return resolve();
      const tail = out.trim().split('\n').slice(-8).join(' | ');
      reject(new ProvisionError(`test shot failed (${code}): ${tail}`, 'verify'));
    });
  });
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$ip = Join-Path $Path 'src\provision\index.ts'
$i = ([IO.File]::ReadAllText($ip, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($i.Contains('log.blockMesh')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $i.Contains($old)) { throw 'verify block has drifted' }
    [IO.File]::WriteAllText($ip, $i.Replace($old, $new), $Utf8)
    Write-Host '  verify reports blockMesh output' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: surface blockMesh output when the test shot fails"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }