#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)
$bom = [Text.UTF8Encoding]::new($true)

Push-Location $Path
try {

[IO.File]::WriteAllText((Join-Path $Path 'scripts\copy-assets.mjs'), @'
#!/usr/bin/env node
/** tsc emits only .js; screens, scripts and the three runtime are copied beside it. */
import { copyFileSync, cpSync, existsSync, mkdirSync } from 'node:fs';
import path from 'node:path';

const pairs = [
  ['src/ui/screens', 'dist/ui/screens', ['.html']],
  ['src/case', 'dist/case', ['.py']],
  ['src/provision', 'dist/provision', ['.sh']],
];

for (const [from, to, exts] of pairs) {
  mkdirSync(to, { recursive: true });
  const { readdirSync } = await import('node:fs');
  for (const name of readdirSync(from)) {
    if (!exts.some((e) => name.endsWith(e))) continue;
    copyFileSync(path.join(from, name), path.join(to, name));
  }
}

// three is vendored so packaging never has to reason about node_modules ignores.
cpSync('node_modules/three/build', 'dist/vendor/three/build', { recursive: true });
cpSync('node_modules/three/examples/jsm', 'dist/vendor/three/examples/jsm', { recursive: true });

console.log('assets copied');

for (const must of ['dist/ui/preload.cjs', 'dist/vendor/three/build/three.module.js', 'dist/vendor/three/examples/jsm/loaders/STLLoader.js']) {
  if (!existsSync(must)) {
    console.error(`${must} missing`);
    process.exit(1);
  }
}
'@)
Write-Host '  copy-assets vendors three' -ForegroundColor DarkGreen

$rp = Join-Path $Path 'src\ui\screens\review.html'
$r = [IO.File]::ReadAllText($rp, [Text.Encoding]::UTF8)
$oldMap = '{ "imports": { "three": "../../../node_modules/three/build/three.module.js", "three/addons/": "../../../node_modules/three/examples/jsm/" } }'
$newMap = '{ "imports": { "three": "../../vendor/three/build/three.module.js", "three/addons/": "../../vendor/three/examples/jsm/" } }'
if (-not $r.Contains($oldMap)) { throw 'import map has drifted' }
[IO.File]::WriteAllText($rp, $r.Replace($oldMap, $newMap), $bom)
Write-Host '  import map points at the vendored copy' -ForegroundColor DarkGreen

$tmp = Join-Path $Path 'scripts\_pkg4.mjs'
[IO.File]::WriteAllText($tmp, @'
import { readFileSync, writeFileSync } from 'node:fs';
const p = JSON.parse(readFileSync('package.json', 'utf8'));
p.build.files = (p.build.files ?? []).filter((f) => f !== 'node_modules/**/*' && f !== '!node_modules/three/examples/**/*');
writeFileSync('package.json', JSON.stringify(p, null, 2) + '\n');
console.log('files: ' + p.build.files.join(', '));
'@)
node $tmp
if ($LASTEXITCODE -ne 0) { throw 'package.json update failed' }
Remove-Item $tmp

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
if (-not (Test-Path 'dist\vendor\three\examples\jsm\loaders\STLLoader.js')) { throw 'vendor copy missing' }

git add -A
git commit -m "fix: vendor three into dist instead of relying on node_modules packaging"
git push
Write-Host "`nBuilt and pushed. Run npm run dist once setup has finished." -ForegroundColor Green
}
finally { Pop-Location }