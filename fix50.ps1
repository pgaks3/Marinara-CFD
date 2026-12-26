#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'

Push-Location $Path
try {
[IO.File]::WriteAllText((Join-Path $Path 'scripts\_patch50.mjs'), @'
import { readFileSync, writeFileSync } from 'node:fs';

function patch(rel, pairs) {
  let t = readFileSync(rel, 'utf8');
  for (const [find, withText] of pairs) {
    if (!t.includes(find)) throw new Error(`anchor missing in ${rel}: ${find.slice(0, 60)}`);
    t = t.replace(find, withText);
  }
  writeFileSync(rel, t);
  console.log('patched ' + rel);
}

const fn = [
  "def fluid_domain(faces, axis, path='model.stl'):",
  '    """Cut the part out of a cylinder on the bore axis: the result is the fluid."""',
  '    solids = gmsh.model.getEntities(3)',
  '    if not solids or len(faces) < 2:',
  '        return None',
  '    others = [a for a in range(3) if a != axis]',
  "    lo = min(f['bbox'][axis] for f in faces)",
  "    hi = max(f['bbox'][axis + 3] for f in faces)",
  "    centre = [(min(f['bbox'][a] for f in faces) + max(f['bbox'][a + 3] for f in faces)) / 2 for a in others]",
  "    radius = max(max(f['bbox'][a + 3] for f in faces) - min(f['bbox'][a] for f in faces) for a in others) * 0.575",
  '    pad = (hi - lo) * 0.1',
  '    start = [0.0, 0.0, 0.0]',
  '    start[others[0]] = centre[0]',
  '    start[others[1]] = centre[1]',
  '    start[axis] = lo - pad',
  '    direction = [0.0, 0.0, 0.0]',
  '    direction[axis] = 1.0',
  '    cyl = gmsh.model.occ.addCylinder(start[0], start[1], start[2], direction[0], direction[1], direction[2], radius)',
  '    cut, _ = gmsh.model.occ.cut([(3, cyl)], solids, removeObject=True, removeTool=False)',
  '    gmsh.model.occ.synchronize()',
  '    if not cut:',
  '        return None',
  "    gmsh.option.setNumber('Mesh.Binary', 0)",
  "    gmsh.option.setNumber('Mesh.MeshSizeFromCurvature', 10)",
  "    gmsh.option.setNumber('Mesh.MeshSizeMax', max(0.6, (hi - lo) / 120))",
  '    gmsh.model.mesh.generate(2)',
  '    gmsh.write(path)',
  '    return path',
  '',
  '',
].join('\n');

patch('src/case/parse.py', [
  ['def main(path):', fn + 'def main(path):'],
  ['    length = max(', "    axis = max(range(3), key=lambda a: max(f['bbox'][a] for f in faces) - min(f['bbox'][a] for f in faces)) if len(faces) >= 2 else 2\n\n    length = max("],
  ["    baffles = sorted({f['name'] for f in faces if f['role'] == 'baffle'})", "    baffles = sorted({f['name'] for f in faces if f['role'] == 'baffle'})\n    stl = fluid_domain(faces, axis)"],
  ["        'hasBreech': any(f['role'] == 'breech' for f in faces),", "        'stl': stl,\n        'hasBreech': any(f['role'] == 'breech' for f in faces),"],
]);

patch('src/case/parse.ts', [
  ['  cellMm: number;', '  cellMm: number;\n  stlPath: string | null;'],
  ['    cellMm: cellFor(raw.lengthMm),', '    cellMm: cellFor(raw.lengthMm),\n    stlPath: raw.stl ?? null,'],
]);

const oldSend = "win.webContents.send('model:loaded', { ...model, path: file, name: path.basename(file), stlUrl: '' }, model.cellMm);";
const newSend = [
  "const stlUrl = model.stlPath ? 'file:///' + backend.toHostPath(backend.caseDir + '/' + model.stlPath).replace(/\\\\/g, '/') : '';",
  "    win.webContents.send('model:loaded', { ...model, path: file, name: path.basename(file), stlUrl }, model.cellMm);",
].join('\n');
patch('src/ui/main.ts', [[oldSend, newSend]]);

const oldBlock = [
  "  await backend.writeFile('system/blockMeshDict', [",
  "    header('dictionary', 'blockMeshDict'),",
  "    '// placeholder block; snappyHexMesh replaces the interior from the surface',",
  "    'vertices ( (-0.01 -0.01 -0.01) (0.01 -0.01 -0.01) (0.01 0.01 -0.01) (-0.01 0.01 -0.01)',",
  "    '           (-0.01 -0.01 0.01) (0.01 -0.01 0.01) (0.01 0.01 0.01) (-0.01 0.01 0.01) );',",
  "    'blocks ( hex (0 1 2 3 4 5 6 7) (40 40 40) simpleGrading (1 1 1) );',",
  "    'boundary ( walls { type wall; faces ( (0 3 2 1) (4 5 6 7) (0 1 5 4) (2 3 7 6) (1 2 6 5) (0 4 7 3) ); } );',",
  "  ].join('\\n'));",
].join('\n');

const newBlock = [
  '  // Background mesh sized to the part; snappyHexMesh carves the real shape out.',
  '  const halfY = ((spec.geometry.boreMm + 2 * spec.geometry.wallMm) / 2000) * 1.5;',
  '  const halfX = (spec.geometry.barrelLengthMm / 2000) * 1.15;',
  '  const nx = Math.max(24, Math.round((halfX * 2) / 0.0015));',
  '  const ny = Math.max(10, Math.round((halfY * 2) / 0.0015));',
  "  const v = (x: number, y: number, z: number) => '(' + x.toFixed(5) + ' ' + y.toFixed(5) + ' ' + z.toFixed(5) + ')';",
  "  await backend.writeFile('system/blockMeshDict', [",
  "    header('dictionary', 'blockMeshDict'),",
  "    'vertices ( ' + v(-halfX, -halfY, -halfY) + ' ' + v(halfX, -halfY, -halfY) + ' ' + v(halfX, halfY, -halfY) + ' ' + v(-halfX, halfY, -halfY),",
  "    '           ' + v(-halfX, -halfY, halfY) + ' ' + v(halfX, -halfY, halfY) + ' ' + v(halfX, halfY, halfY) + ' ' + v(-halfX, halfY, halfY) + ' );',",
  "    'blocks ( hex (0 1 2 3 4 5 6 7) (' + nx + ' ' + ny + ' ' + ny + ') simpleGrading (1 1 1) );',",
  "    'boundary ( walls { type wall; faces ( (0 3 2 1) (4 5 6 7) (0 1 5 4) (2 3 7 6) (1 2 6 5) (0 4 7 3) ); } );',",
  "  ].join('\\n'));",
].join('\n');

patch('src/case/writer.ts', [[oldBlock, newBlock]]);
'@)
node scripts/_patch50.mjs
if ($LASTEXITCODE -ne 0) { throw 'patch failed' }
Remove-Item scripts\_patch50.mjs

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "feat: write the fluid surface and size the background mesh"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }