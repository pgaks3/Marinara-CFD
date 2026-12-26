#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

$old = @'
  const baffles: BaffleReview[] = raw.baffleNames.map((name: string, i: number) => ({
    baffleId: name,
    index: i + 1,
    confidence: 'medium',
    accepted: false,
    pathways: [],
  }));
'@ -replace "`r`n", "`n"

$new = @'
  // Every baffle starts as a plain bore hole; the designer splits it if the shape differs.
  const NOMINAL_BORE_MM = 9;
  const borePath = (i: number) => ({
    id: `p${i}`,
    kind: 'bore' as const,
    widthMm: NOMINAL_BORE_MM,
    areaMm2: (Math.PI / 4) * NOMINAL_BORE_MM ** 2,
    plateThicknessMm: 1.2,
    treatment: 'resolve' as const,
    discharge: 'bore' as const,
    confirmed: false,
  });

  const baffles: BaffleReview[] = raw.baffleNames.map((name: string, i: number) => ({
    baffleId: name,
    index: i + 1,
    confidence: 'medium',
    accepted: false,
    pathways: [borePath(i + 1)],
  }));
  notes.push('each baffle got a 9 mm bore opening — split it if the shape differs');
'@ -replace "`r`n", "`n"

Push-Location $Path
try {
$pp = Join-Path $Path 'src\case\parse.ts'
$p = ([IO.File]::ReadAllText($pp, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
if ($p.Contains('NOMINAL_BORE_MM')) {
    Write-Host '  already patched' -ForegroundColor DarkGray
} else {
    if (-not $p.Contains($old)) { throw 'baffle mapping has drifted' }
    [IO.File]::WriteAllText($pp, $p.Replace($old, $new), $Utf8)
    Write-Host '  default bore pathway' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "feat: default bore opening on parsed baffles"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }