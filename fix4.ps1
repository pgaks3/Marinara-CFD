#requires -Version 5.1
# BarrelCFD — repair double-encoded em dashes across the source tree.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)
$bad = [string][char]0xE2 + [char]0x20AC + [char]0x22
$dash = [string][char]0x2014

Push-Location $Path
try {
  $total = 0
  Get-ChildItem 'src' -Recurse -Include *.ts, *.cts, *.html | ForEach-Object {
      $t = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
      $n = ([regex]::Matches($t, [regex]::Escape($bad))).Count
      if ($n -gt 0) {
          [IO.File]::WriteAllText($_.FullName, $t.Replace($bad, $dash), $Utf8)
          Write-Host "  $($_.Name): $n" -ForegroundColor DarkGreen
          $total += $n
      }
  }
  Write-Host "  replaced $total" -ForegroundColor Green

  npm run build
  if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

  git add -A
  git commit -m "fix: repair double-encoded em dashes"
  git push
}
finally { Pop-Location }