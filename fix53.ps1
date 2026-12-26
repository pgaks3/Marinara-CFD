#requires -Version 5.1
$ErrorActionPreference = 'Stop'
Push-Location 'D:\dev\barrelcfd'
try {
    $p = 'src\case\parse.ts'
    $t = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)
    $old = "    baffleCount: number;`n  };"
    $new = "    baffleCount: number;`n    outerRadiusMm: number;`n  };"
    if ($t.Contains('outerRadiusMm: number;')) { 'already patched' }
    elseif (-not $t.Contains($old)) { throw 'geometry type not found' }
    else { [IO.File]::WriteAllText($p, $t.Replace($old, $new), [Text.UTF8Encoding]::new($false)); 'patched' }
    npm run build
    if ($LASTEXITCODE -ne 0) { throw 'build failed' }
}
finally { Pop-Location }