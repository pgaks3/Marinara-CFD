#requires -Version 5.1
# BarrelCFD — preview placeholder, full preset/material lists, parse error wording.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)
$bom = [Text.UTF8Encoding]::new($true)

Push-Location $Path
try {

# ---------------------------------------------------------------- preview state
$rr = Join-Path $Path 'src\ui\screens\review.ts'
$t = ([IO.File]::ReadAllText($rr, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"
$old = @'
  st.load(m.baffles, cell, m.geometry);
  preview ??= createPreview($('preview'));
  if (m.stlUrl) void preview.load(m.stlUrl).catch((e: unknown) => {
    $('banner').textContent = `preview failed: ${(e as Error).message}`;
    $('banner').classList.remove('hid');
  });
'@ -replace "`r`n", "`n"
$new = @'
  st.load(m.baffles, cell, m.geometry);
  if (m.stlUrl) {
    $('preview').innerHTML = '';
    preview ??= createPreview($('preview'));
    void preview.load(m.stlUrl).catch((e: unknown) => {
      $('banner').textContent = `preview failed: ${(e as Error).message}`;
      $('banner').classList.remove('hid');
    });
  } else {
    preview?.dispose();
    preview = null;
    $('preview').innerHTML = '<div style="height:100%;display:grid;place-items:center;color:var(--muted);font-size:11.5px;padding:0 18px;text-align:center">No 3D preview with the mock engine</div>';
  }
'@ -replace "`r`n", "`n"
if (-not $t.Contains($old)) { throw 'preview block not found in review.ts' }
$t = $t.Replace($old, $new)
[IO.File]::WriteAllText($rr, $t, $Utf8)
Write-Host '  preview placeholder' -ForegroundColor DarkGreen

# ---------------------------------------------------------------- cartridges
$rp = Join-Path $Path 'src\ui\screens\review.html'
$h = [IO.File]::ReadAllText($rp, [Text.Encoding]::UTF8)
$cartOld = '<option value="9x19-sub">9&times;19 subsonic</option>'
$cartNew = $cartOld + '<option value="45acp-sub">.45 ACP subsonic</option>'
if ($h.Contains($cartOld) -and -not $h.Contains('45acp-sub')) { $h = $h.Replace($cartOld, $cartNew) }

$matOld = '<option value="pacf">PA-CF</option><option value="ppacf">PPA-CF</option><option value="174">17-4</option>'
$matNew = '<optgroup label="Filament"><option value="pacf">PA-CF</option><option value="pa6gf">PA6-GF</option><option value="pa12">PA12</option><option value="petgcf">PETG-CF</option><option value="asa">ASA</option><option value="pc">PC</option><option value="ppacf">PPA-CF</option><option value="pei">PEI (Ultem)</option><option value="peek">PEEK</option><option value="pla">PLA</option></optgroup><optgroup label="Metal"><option value="174">17-4 PH</option><option value="316">316L</option><option value="ti">Titanium 6Al-4V</option><option value="inconel">Inconel 718</option><option value="6061">6061-T6</option><option value="csteel">Carbon steel</option></optgroup>'
if (-not $h.Contains($matOld)) { throw 'material options not found' }
$h = $h.Replace($matOld, $matNew)
[IO.File]::WriteAllText($rp, $h, $bom)
Write-Host '  cartridges and materials' -ForegroundColor DarkGreen

# ---------------------------------------------------------------- parse wording
[IO.File]::WriteAllText((Join-Path $Path 'src\case\describeParse.ts'), @'
/** Parse failures in designer words; the raw message is kept as a suffix. */
const RULES: [RegExp, string][] = [
  [/not JSON/i, 'The parser ran but returned nothing usable \u2014 gmsh is probably missing from the engine.'],
  [/breech_face|cap_face/, 'The file needs a face named breech_face and one named cap_face. Rename them in CAD and re-export.'],
  [/could not read the STEP|no such file/i, 'The STEP file could not be opened. Check that it exports cleanly and try again.'],
  [/gmsh|python3/i, 'The geometry engine did not start. Run setup again, then retry.'],
];

export function explainParse(message: string): string {
  for (const [re, text] of RULES) if (re.test(message)) return `${text} (${message})`;
  return message;
}
'@)
Write-Host '  src/case/describeParse.ts' -ForegroundColor DarkGreen

$mp = Join-Path $Path 'src\ui\main.ts'
$m = [IO.File]::ReadAllText($mp, [Text.Encoding]::UTF8)
if (-not $m.Contains('explainParse')) {
    $impAnchor = "import { parseStep } from '../case/parse.js';"
    if (-not $m.Contains($impAnchor)) { throw 'parseStep import not found' }
    $m = $m.Replace($impAnchor, $impAnchor + "`nimport { explainParse } from '../case/describeParse.js';")
    $bannerAnchor = "win.webContents.send('review:banner', (e as Error).message);"
    if (-not $m.Contains($bannerAnchor)) { throw 'banner send not found' }
    $m = $m.Replace($bannerAnchor, "win.webContents.send('review:banner', explainParse((e as Error).message));")
    [IO.File]::WriteAllText($mp, $m, $Utf8)
    Write-Host '  parse errors explained' -ForegroundColor DarkGreen
}

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "feat: preview placeholder, full material and cartridge lists, parse wording"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }