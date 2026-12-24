#requires -Version 7.0
<#
  Emits one combined bootstrap from a base script and one or more addenda.

  Each addendum is cut at its first '# ----' section banner, and its trailing
  harness — its own Push-Location/try/finally and its own MANIFEST block — is
  removed, so only the base's body and the shared finish survive.

  Patch-Source inserts after an anchor; Patch-Replace substitutes a string. Both
  are injected here because addenda define them in the preamble that gets stripped.

  The result is parsed and shape-checked before it is written.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Base,
    [Parameter(Mandatory)][string[]]$Add,
    [string]$Out = '.\barrelcfd-bootstrap-all.ps1'
)
$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false)

# -File mode passes a comma list as one string, so flatten before use.
$Add = @($Add | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if (-not $Add.Count) { throw 'no addenda given' }

function Read-Text([string]$p) {
    if (-not (Test-Path -LiteralPath $p)) { throw "missing: $p" }
    (Get-Content -LiteralPath $p -Raw) -replace "`r`n", "`n"
}

$base = Read-Text $Base
$cut = [regex]::Match($base, "(?m)^Write-Source 'MANIFEST\.sha256'")
if (-not $cut.Success) { throw "base has no MANIFEST marker" }
$head = $base.Substring(0, $cut.Index)

$helper = @'

function Patch-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][string]$Anchor, [Parameter(Mandatory)][string]$Insert, [Parameter(Mandatory)][string]$Marker)
    $full = Join-Path $Path $Rel
    if (-not (Test-Path -LiteralPath $full)) { throw "patch target missing: $Rel" }
    $text = [IO.File]::ReadAllText($full)
    if ($text.Contains($Marker)) { Write-Host "  patched $Rel (already)"; return }
    if (-not $text.Contains($Anchor)) { throw "patch anchor missing in ${Rel}: $Anchor" }
    [IO.File]::WriteAllText($full, $text.Replace($Anchor, $Anchor + $Insert), $utf8)
    Write-Host "  patched $Rel"
}

function Patch-Replace {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][string]$Find, [Parameter(Mandatory)][string]$With, [Parameter(Mandatory)][string]$Marker)
    $full = Join-Path $Path $Rel
    if (-not (Test-Path -LiteralPath $full)) { throw "patch target missing: $Rel" }
    $text = [IO.File]::ReadAllText($full)
    if ($text.Contains($Marker)) { Write-Host "  replaced $Rel (already)"; return }
    if (-not $text.Contains($Find)) { throw "replace target missing in ${Rel}: $Find" }
    [IO.File]::WriteAllText($full, $text.Replace($Find, $With), $utf8)
    Write-Host "  replaced $Rel"
}
'@

$parts = foreach ($file in $Add) {
    $text = Read-Text $file

    $m = [regex]::Match($text, "(?m)^# -{4,} ")
    if (-not $m.Success) { throw "$file has no '# ----' section banner" }
    $body = $text.Substring($m.Index)

    # Two things must go: the addendum's own MANIFEST/finish block, and its own
    # Push-Location/try/finally harness. Whichever starts first wins.
    $cuts = @()
    $manifest = [regex]::Match($body, "(?m)^Write-Source 'MANIFEST\.sha256'")
    if ($manifest.Success) { $cuts += $manifest.Index }

    $pushes = [regex]::Matches($body, '(?m)^Push-Location \$Path\s*$')
    if ($pushes.Count) {
        # Last occurrence, not first: embedded source can contain this line too.
        $last = $pushes[$pushes.Count - 1]
        if (-not $body.Substring($last.Index).Contains('finally { Pop-Location }')) {
            throw "$file has a Push-Location with no matching finally"
        }
        $cuts += $last.Index
    }

    if (-not $cuts.Count) { throw "$file has neither a MANIFEST block nor a trailing harness to strip" }
    $body.Substring(0, [int](($cuts | Measure-Object -Minimum).Minimum)).TrimEnd()
}

$finish = @'

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nFiles written: $($Manifest.Count)" -ForegroundColor Cyan

if ($Init -and -not (Test-Path -LiteralPath (Join-Path $Path '.git'))) {
    Push-Location $Path
    try { git init --initial-branch=main | Out-Null }
    finally { Pop-Location }
}

if (-not $SkipInstall) {
    Push-Location $Path
    try {
        npm install --no-audit --no-fund
        npm run typecheck
        $tests = Get-ChildItem -Path (Join-Path $Path 'src') -Recurse -Filter '*.selftest.ts'
        $main = Join-Path $Path 'src\backend\selftest.ts'
        $all = @($main) + ($tests.FullName)
        foreach ($t in $all) {
            Write-Host "  test $t" -ForegroundColor Cyan
            node --experimental-strip-types $t
            if ($LASTEXITCODE -ne 0) { throw "selftest failed: $t" }
        }
    }
    finally { Pop-Location }
}
Write-Host "`nDone." -ForegroundColor Green
'@

$inject = if ($head.Contains('function Patch-Source')) { '' } else { $helper }
$merged = $head + $inject + ($parts -join "`n") + "`n" + $finish

# Shape checks. Frames must balance rather than hit a magic number, because the
# base may or may not open one of its own.
$tokens = $null
$errors = $null
[void][Management.Automation.Language.Parser]::ParseInput($merged, [ref]$tokens, [ref]$errors)
if ($errors.Count) {
    $first = $errors[0]
    throw "merged output does not parse: $($first.Message) at line $($first.Extent.StartLineNumber)"
}

$pushes = ([regex]::Matches($merged, '(?m)^\s*Push-Location\s+\S+\s*$')).Count
$pops = ([regex]::Matches($merged, 'finally\s*\{\s*Pop-Location\s*\}')).Count
if ($pushes -lt 1) { throw 'merged output has no Push-Location at all' }
if ($pushes -ne $pops) { throw "unbalanced location frames: $pushes Push-Location, $pops Pop-Location" }
foreach ($pair in @(
    @{ Name = 'MANIFEST write'; Pattern = "(?m)^Write-Source 'MANIFEST\.sha256'"; Expect = 1 }
    @{ Name = '#requires'; Pattern = '#requires -Version'; Expect = 1 }
    @{ Name = 'Patch-Source definition'; Pattern = 'function Patch-Source'; Expect = 1 }
    @{ Name = 'Patch-Replace definition'; Pattern = 'function Patch-Replace'; Expect = 1 }
)) {
    $n = ([regex]::Matches($merged, $pair.Pattern)).Count
    if ($n -ne $pair.Expect) { throw "merged output has $n of '$($pair.Name)', expected $($pair.Expect)" }
}

$outFull = if ([IO.Path]::IsPathRooted($Out)) { $Out } else { Join-Path (Get-Location).Path $Out }
[IO.File]::WriteAllText($outFull, $merged, $utf8)
Write-Host "wrote $Out — $($Add.Count) addenda, $(([regex]::Matches($merged, 'Write-Source ')).Count) source blocks, $pushes frames" -ForegroundColor Cyan
