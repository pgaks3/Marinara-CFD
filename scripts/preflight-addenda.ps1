#requires -Version 7.0
<#
  Preflight for the addendum chain. Checks presence, merge shape, patch ordering,
  target collisions, and that the merged output parses with balanced location
  frames. Never touches the working tree. Exit code 1 on any failure.

  MANIFEST.sha256 is skipped by the collision check: every addendum writes it and
  the merge strips it, so it is never a real duplicate. A later writer of the same
  path is an override, not a collision — merge order makes last-wins explicit.
#>
[CmdletBinding()]
param(
    [string]$Path = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Base = 'barrelcfd-bootstrap.ps1'
$Addenda = @(
    'barrelcfd-add-baffles.ps1'
    'barrelcfd-add-features.ps1'
    'barrelcfd-add-case.ps1'
    'barrelcfd-add-ui.ps1'
    'barrelcfd-add-provision.ps1'
    'barrelcfd-add-wiring.ps1'
    'barrelcfd-add-screens.ps1'
    'barrelcfd-add-crash.ps1'
    'barrelcfd-add-context.ps1'
)

$failures = [Collections.Generic.List[string]]::new()
$passes = [Collections.Generic.List[string]]::new()

function Pass([string]$m) { $passes.Add($m) }
function Fail([string]$m) { $failures.Add($m) }

# 1. every script present
$chain = @($Base) + $Addenda
foreach ($f in $chain) {
    if (Test-Path -LiteralPath (Join-Path $Path $f)) { Pass "present: $f" }
    else { Fail "missing: $f" }
}
if ($failures.Count) {
    $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }
    Write-Host "`nCannot continue: chain incomplete." -ForegroundColor Red
    exit 1
}

# 1b. merge shape — a banner, plus something the merge can strip at the tail
foreach ($f in $Addenda) {
    $text = [IO.File]::ReadAllText((Join-Path $Path $f))
    if ([regex]::IsMatch($text, "(?m)^# -{4,} ")) { Pass "section banner: $f" }
    else { Fail "no '# ----' section banner: $f — merge will reject it" }

    $hasManifest = $text.Contains("Write-Source 'MANIFEST.sha256'")
    $hasHarness = [regex]::IsMatch($text, '(?m)^Push-Location \$Path\s*$') -and $text.Contains('finally { Pop-Location }')
    if ($hasManifest -or $hasHarness) { Pass "strippable tail: $f" }
    else { Fail "no MANIFEST block and no trailing harness: $f — nothing for the merge to strip" }
}

# 2 + 3. collisions and patch ordering, walked in merge order
$written = [Collections.Generic.List[string]]::new()
foreach ($f in $chain) {
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $Path $f))) {
        $w = [regex]::Match($line, "Write-Source '([^']+)'")
        if ($w.Success) {
            $rel = $w.Groups[1].Value
            if ($rel -eq 'MANIFEST.sha256') { continue }
            if ($written.Contains($rel)) { Pass "overrides $rel in $f" }
            else { $written.Add($rel); Pass "writes $rel" }
        }

        $p = [regex]::Match($line, "Patch-Source -Rel '([^']+)'")
        if ($p.Success) {
            $rel = $p.Groups[1].Value
            if ($written.Contains($rel)) { Pass "patches $rel after it is written ($f)" }
            else { Fail "patch target $rel not written by an earlier script ($f)" }
        }
    }
}

# 4. merge and inspect the result
$out = Join-Path ([IO.Path]::GetTempPath()) "barrelcfd-merge-check-$PID.ps1"
$addList = ($Addenda | ForEach-Object { Join-Path $Path $_ }) -join ','
try {
    $merge = Join-Path $Path 'merge-bootstrap.ps1'
    $mergeLog = ''
    if (-not (Test-Path -LiteralPath $merge)) { Fail 'merge-bootstrap.ps1 missing' }
    else {
        $mergeLog = (& pwsh -NoProfile -File $merge -Base (Join-Path $Path $Base) -Add $addList -Out $out 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $out)) {
            Fail "merge failed: $($mergeLog -split "`n" | Select-Object -Last 3)"
        } else {
            $merged = [IO.File]::ReadAllText($out)

            $tok = $null
            $errs = $null
            [void][Management.Automation.Language.Parser]::ParseInput($merged, [ref]$tok, [ref]$errs)
            if ($errs.Count) { Fail "merged output does not parse: $($errs[0].Message) line $($errs[0].Extent.StartLineNumber)" }
            else { Pass 'merged output parses' }

            $pushes = ([regex]::Matches($merged, '(?m)^\s*Push-Location\s+\S+\s*$')).Count
            $pops = ([regex]::Matches($merged, 'finally\s*\{\s*Pop-Location\s*\}')).Count
            if ($pushes -eq $pops -and $pushes -ge 1) { Pass "balanced location frames: $pushes" }
            else { Fail "unbalanced location frames: $pushes Push-Location, $pops Pop-Location" }

            foreach ($pair in @(
                @{ Name = 'MANIFEST write'; Pattern = "(?m)^Write-Source 'MANIFEST\.sha256'"; Expect = 1 }
                @{ Name = '#requires header'; Pattern = '#requires -Version'; Expect = 1 }
            )) {
                $n = ([regex]::Matches($merged, $pair.Pattern)).Count
                if ($n -eq $pair.Expect) { Pass "$($pair.Name): $n" }
                else { Fail "$($pair.Name): $n, expected $($pair.Expect)" }
            }

            foreach ($marker in @('startCrashCapture()', 'watchIpc(ipcMain)', 'bindWindow(win)',
                                  'safeContext()', 'collectContext', 'make-icon.mjs', 'crashDir',
                                  'crashOut', "setScreen('review')", "setScreen('setup')")) {
                if ($merged.Contains($marker)) { Pass "merged contains $marker" }
                else { Fail "merged is missing $marker" }
            }
        }
    }
}
finally {
    if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue }
}

# report
Write-Host ''
foreach ($p in $passes) { Write-Host "ok   $p" -ForegroundColor DarkGray }
foreach ($f in $failures) { Write-Host "FAIL $f" -ForegroundColor Red }
Write-Host ''
if ($failures.Count) {
    Write-Host "$($failures.Count) failed, $($passes.Count) passed." -ForegroundColor Red
    exit 1
}
Write-Host "All $($passes.Count) checks passed. Merge with:" -ForegroundColor Green
Write-Host "  pwsh -File .\merge-bootstrap.ps1 -Base .\$Base -Add $($Addenda -join ',')" -ForegroundColor Cyan
