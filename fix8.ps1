#requires -Version 5.1
# BarrelCFD — mojibake repair; screens become ASCII via HTML entities.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)
$bom = [Text.UTF8Encoding]::new($true)

# mojibake -> real character
$pairs = @(
  @(([string][char]0xE2 + [char]0x20AC + [char]0x201D), [string][char]0x2014),
  @(([string][char]0xE2 + [char]0x20AC + [char]0x22),   [string][char]0x2014),
  @(([string][char]0xE2 + [char]0x20AC + [char]0x2013), [string][char]0x2013),
  @(([string][char]0xE2 + [char]0x20AC + [char]0xA6),   [string][char]0x2026),
  @(([string][char]0xC3 + [char]0x2014),                [string][char]0xD7),
  @(([string][char]0xC2 + [char]0xB0),                  [string][char]0xB0),
  @(([string][char]0xC3 + [char]0x2018),                [string][char]0x2019)
)

# real character -> HTML entity, for .html only
$entities = @(
  @([string][char]0x2014, '&mdash;'),
  @([string][char]0x2013, '&ndash;'),
  @([string][char]0xD7,   '&times;'),
  @([string][char]0xB0,   '&deg;'),
  @([string][char]0x2026, '&hellip;')
)

Push-Location $Path
try {
  $fixed = 0

  Get-ChildItem 'src' -Recurse -File | Where-Object { $_.Extension -in '.ts', '.cts' } | ForEach-Object {
      $t = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
      $before = $t
      foreach ($p in $pairs) { $t = $t.Replace($p[0], $p[1]) }
      if ($t -ne $before) { [IO.File]::WriteAllText($_.FullName, $t, $Utf8); Write-Host "  $($_.Name)" -ForegroundColor DarkGreen; $fixed++ }
  }

  Get-ChildItem 'src\ui\screens\*.html' | ForEach-Object {
      $t = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
      foreach ($p in $pairs) { $t = $t.Replace($p[0], $p[1]) }
      foreach ($e in $entities) { $t = $t.Replace($e[0], $e[1]) }
      [IO.File]::WriteAllText($_.FullName, $t, $bom)
      Write-Host "  $($_.Name) -> entities" -ForegroundColor DarkGreen
      $fixed++
  }

  Write-Host "  $fixed file(s) touched" -ForegroundColor Green

  npm run build
  if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

  git add -A
  git commit -m "fix: repair mojibake, screens use HTML entities"
  git push
}
finally { Pop-Location }