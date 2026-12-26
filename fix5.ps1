#requires -Version 5.1
# BarrelCFD — restore the UTF-8 BOM on the screens.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'

Push-Location $Path
try {
  Get-ChildItem 'src\ui\screens\*.html' | ForEach-Object {
      $t = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
      [IO.File]::WriteAllText($_.FullName, $t, [Text.UTF8Encoding]::new($true))
      Write-Host "  BOM restored: $($_.Name)" -ForegroundColor DarkGreen
  }

  npm run build
  if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

  git add -A
  git commit -m "fix: keep BOM on screens so UTF-8 decodes correctly"
  git push
}
finally { Pop-Location }