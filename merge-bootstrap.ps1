#requires -Version 7.0
<#
  Emits one combined bootstrap from a base script and one or more addenda.

  Each addendum is cut at its first '# ----' section banner, and its trailing
  harness — its own Push-Location/try/finally and its own MANIFEST block — is
  removed, so only the base's body and the shared finish survive.

  The result is parsed and counted before it is written; a bad strip fails here
  rather than at line 400 of a real run.

  Usage: pwsh -File .\merge-bootstrap.ps1 `
           -Base .\barrelcfd-bootstrap.ps1 `
           -Add .\barrelcfd-add-baffles.ps1,.\barrelcfd-add-features.ps1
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

# Some base revisions wrap everything in Push-Location/try; this one writes via
# absolute paths and only frames the install blocks. Adapt the counts to it.
$baseFramed = $head.Contains('Push-Location $Path')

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

    $pushes = [regex]::Matches($body, "(?m)^Push-Location \$Path\s*$")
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

$finish = @(
    ''
    'Write-Source ''MANIFEST.sha256'' ($Manifest -join "`n")'
    'Write-Host "`nFiles written: $($Manifest.Count)" -ForegroundColor Cyan'
    ''
    'if ($Init -and -not (Test-Path -LiteralPath (Join-Path $Path ''.git''))) {'
    '    Push-Location $Path'
    '    try { git init --initial-branch=main | Out-Null }'
    '    finally { Pop-Location }'
    '}'
    ''
    'if (-not $SkipInstall) {'
    '    Push-Location $Path'
    '    try {'
    '        npm install --no-audit --no-fund'
    '        npm run typecheck'
    '        $tests = Get-ChildItem -Path (Join-Path $Path ''src'') -Recurse -Filter ''*.selftest.ts'''
    '        $main = Join-Path $Path ''src\backend\selftest.ts'''
    '        $all = @($main) + ($tests.FullName)'
    '        foreach ($t in $all) {'
    '            Write-Host "  test $t" -ForegroundColor Cyan'
    '            node --experimental-strip-types $t'
    '            if ($LASTEXITCODE -ne 0) { throw "selftest failed: $t" }'
    '        }'
    '    }'
    '    finally { Pop-Location }'
    '}'
    'Write-Host "`nDone." -ForegroundColor Green'
) -join "`n"

$merged = $head + ($parts -join "`n") + "`n" + $finish

# The output must be one script with the right number of location frames.
# Framed base: its own Push-Location, plus two guarded ones in the finish, and
# two finally (the base's sits above the MANIFEST cut and does not survive).
# Flat base: only the two guarded frames in the finish.
$pushExpect = if ($baseFramed) { 3 } else { 2 }

$tokens = $null
$errors = $null
[void][Management.Automation.Language.Parser]::ParseInput($merged, [ref]$tokens, [ref]$errors)
if ($errors.Count) {
    $first = $errors[0]
    throw "merged output does not parse: $($first.Message) at line $($first.Extent.StartLineNumber)"
}
foreach ($pair in @(
    @{ Name = 'Push-Location $Path'; Pattern = "(?m)^\s*Push-Location \$Path\s*$"; Expect = $pushExpect }
    @{ Name = 'finally { Pop-Location }'; Pattern = 'finally \{ Pop-Location \}'; Expect = 2 }
    @{ Name = '#requires'; Pattern = '#requires -Version'; Expect = 1 }
    @{ Name = 'MANIFEST write'; Pattern = "(?m)^Write-Source 'MANIFEST\.sha256'"; Expect = 1 }
)) {
    $n = ([regex]::Matches($merged, $pair.Pattern)).Count
    if ($n -ne $pair.Expect) { throw "merged output has $n of '$($pair.Name)', expected $($pair.Expect)" }
}

$outFull = if ([IO.Path]::IsPathRooted($Out)) { $Out } else { Join-Path (Get-Location).Path $Out }
[IO.File]::WriteAllText($outFull, $merged, $utf8)
Write-Host "wrote $Out — $($Add.Count) addenda, $(([regex]::Matches($merged, 'Write-Source ')).Count) source blocks" -ForegroundColor Cyan
