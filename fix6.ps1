#requires -Version 5.1
# BarrelCFD — repair mojibake dashes (U+201D variant) and restore screen BOMs.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)
$dash = [string][char]0x2014
$bad = @(
    [string][char]0xE2 + [char]0x20AC + [char]0x201D,
    [string][char]0xE2 + [char]0x20AC + [char]0x22
)

Push-Location $Path
try {
  Get-ChildItem 'src' -Recurse -File | Where-Object { $_.Extension -in '.ts', '.cts' } | ForEach-Object {
      $t = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
      $n = 0
      foreach ($b in $bad) {
          $c = ([regex]::Matches($t, [regex]::Escape($b))).Count
          if ($c -gt 0) { $t = $t.Replace($b, $dash); $n += $c }
      }
      if ($n -gt 0) {
          [IO.File]::WriteAllText($_.FullName, $t, $Utf8)
          Write-Host "  $($_.Name): $n" -ForegroundColor DarkGreen
      }
  }

  Get-ChildItem 'src\ui\screens\*.html' | ForEach-Object {
      $t = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
      [IO.File]::WriteAllText($_.FullName, $t, [Text.UTF8Encoding]::new($true))
      Write-Host "  BOM restored: $($_.Name)" -ForegroundColor DarkGreen
  }

  npm run build
  if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

  git add -A
  git commit -m "fix: repair mojibake dashes and restore screen BOMs"
  git push
}
finally { Pop-Location }