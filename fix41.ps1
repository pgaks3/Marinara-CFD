#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$oldCapture = @'
  private async capture(argv: string[]): Promise<CommandResult> {
    const started = Date.now();
    return new Promise((resolve, reject) => {
      const child = spawn(argv[0]!, argv.slice(1), { windowsHide: true });
      let stdout = '', stderr = '';
      child.stdout.on('data', d => { stdout += d; });
      child.stderr.on('data', d => { stderr += d; });
      child.on('error', reject);
      child.on('close', code => resolve({ code: code ?? 1, stdout, stderr, durationMs: Date.now() - started }));
    });
  }
'@ -replace "`r`n", "`n"

$newCapture = @'
  private async capture(argv: string[], stdin?: string): Promise<CommandResult> {
    const started = Date.now();
    return new Promise((resolve, reject) => {
      const child = spawn(argv[0]!, argv.slice(1), { windowsHide: true });
      let stdout = '', stderr = '';
      child.stdout.on('data', d => { stdout += d; });
      child.stderr.on('data', d => { stderr += d; });
      child.on('error', reject);
      child.on('close', code => resolve({ code: code ?? 1, stdout, stderr, durationMs: Date.now() - started }));
      child.stdin.end(stdin ?? '');
    });
  }
'@ -replace "`r`n", "`n"

$oldStage = @'
    await this.exec(['bash', '-c', `cat > ${shqPath(path)} && chmod +x ${shqPath(path)}`], { stdin: body });
    return path;
'@ -replace "`r`n", "`n"

$newStage = @'
    // exec() would call run(), which needs a wrapper: recursion. capture() does not.
    const staged = await this.capture(
      [this.exe, '-d', this.cfg.distro, '-u', this.cfg.user, '--',
        'bash', '-c', `cat > ${shqPath(path)} && chmod +x ${shqPath(path)}`],
      body,
    );
    if (staged.code !== 0) {
      throw new BackendUnavailableError(this.kind, `could not stage the job script: ${staged.stderr}`);
    }
    return path;
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$wp = Join-Path $Path 'src\backend\wsl.ts'
$w = ([IO.File]::ReadAllText($wp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($w.Contains('recursion. capture() does not')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $w.Contains($oldCapture)) { throw 'capture has drifted' }
    if (-not $w.Contains($oldStage)) { throw 'wrapper stage call has drifted' }
    $w = $w.Replace($oldCapture, $newCapture)
    $w = $w.Replace($oldStage, $newStage)
    [IO.File]::WriteAllText($wp, $w, $Utf8)
    Write-Host '  wrapper stages without recursion' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "fix: stage job scripts without recursing through run()"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }