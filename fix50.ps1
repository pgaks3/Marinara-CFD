#requires -Version 5.1
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'

Push-Location $Path
try {
[IO.File]::WriteAllText((Join-Path $Path 'scripts\_patch52.mjs'), @'
import { readFileSync, writeFileSync } from 'node:fs';
function patch(rel, pairs) {
  let t = readFileSync(rel, 'utf8');
  for (const [find, withText] of pairs) {
    if (!t.includes(find)) throw new Error(`anchor missing in ${rel}: ${find.slice(0, 70)}`);
    t = t.replace(find, withText);
  }
  writeFileSync(rel, t);
  console.log('patched ' + rel);
}

const rotate = [
  '    ents = gmsh.model.getEntities()',
  '    boxes = [gmsh.model.getBoundingBox(d, t) for d, t in ents]',
  '    mins = [min(b[i] for b in boxes) for i in range(3)]',
  '    maxs = [max(b[i + 3] for b in boxes) for i in range(3)]',
  '    long = max(range(3), key=lambda a: maxs[a] - mins[a])',
  '    # OpenFOAM wants the part along x; rotate the whole model if it is not.',
  '    if long == 1:',
  '        gmsh.model.occ.rotate(ents, 0, 0, 0, 0, 0, 1, -math.pi / 2)',
  '        gmsh.model.occ.synchronize()',
  '    elif long == 2:',
  '        gmsh.model.occ.rotate(ents, 0, 0, 0, 0, 1, 0, math.pi / 2)',
  '        gmsh.model.occ.synchronize()',
  '',
].join('\n');

const centre = [
  '    shift = [0.0, 0.0, 0.0]',
  '    shift[others[0]] = -centre[0]',
  '    shift[others[1]] = -centre[1]',
  '    shift[axis] = -((lo + hi) / 2)',
  '    gmsh.model.occ.translate(cut, shift[0], shift[1], shift[2])',
  '    gmsh.model.occ.synchronize()',
].join('\n');

patch('src/case/parse.py', [
  ['import json', 'import json\nimport math'],
  ['    gmsh.model.occ.importShapes(path)\n    gmsh.model.occ.synchronize()', '    gmsh.model.occ.importShapes(path)\n    gmsh.model.occ.synchronize()\n\n' + rotate],
  ['    if not cut:\n        return None', '    if not cut:\n        return None\n\n' + centre],
  ["    stl = fluid_domain(faces, axis)", "    stl = fluid_domain(faces, axis)\n    radius_mm = max(max(f['bbox'][a + 3] for f in faces) - min(f['bbox'][a] for f in faces) for a in range(3) if a != axis) / 2 * 1.15"],
  ["        'stl': stl,", "        'stl': stl,\n        'radiusMm': round(radius_mm, 3),"],
]);

patch('src/case/parse.ts', [
  ['      baffleCount: baffles.length,', '      baffleCount: baffles.length,\n      outerRadiusMm: raw.radiusMm,'],
]);

patch('src/case/spec.ts', [
  ['  boreMm: number;', '  boreMm: number;\n  /** Radius of the fluid surface, mm. Sizes the background mesh. */\n  outerRadiusMm?: number;'],
  ['  subdomains: number;', '  subdomains: number;\n  /** Host path of the fluid surface to copy into the case. */\n  stlPath?: string;'],
]);

patch('src/ui/specFromState.ts', [
  ['  reflexBehindMuzzleMm?: number;', '  reflexBehindMuzzleMm?: number;\n  stlPath?: string;'],
  ['    subdomains: s.subdomains,', '    subdomains: s.subdomains,\n    ...(s.stlPath ? { stlPath: s.stlPath } : {}),'],
]);

patch('src/ui/main.ts', [
  ["const stlUrl = model.stlPath ? 'file:///' + backend.toHostPath(backend.caseDir + '/' + model.stlPath).replace(/\\\\/g, '/') : '';",
   "const stlHost = model.stlPath ? backend.toHostPath(backend.caseDir + '/' + model.stlPath) : '';\n    const stlUrl = stlHost ? 'file:///' + stlHost.replace(/\\\\/g, '/') : '';"],
  ['win.webContents.send(\'model:loaded\', { ...model, path: file, name: path.basename(file), stlUrl }, model.cellMm);',
   'win.webContents.send(\'model:loaded\', { ...model, path: file, name: path.basename(file), stlUrl, stlHost }, model.cellMm);'],
]);

patch('src/ui/screens/review.ts', [
  ['  geometry: st.geo(),', '  geometry: st.geo(),\n  stlPath: $(\'fname\').dataset.stl ?? null,'],
  ['  $(\'fname\').dataset.path = m.path;', '  $(\'fname\').dataset.path = m.path;\n  $(\'fname\').dataset.stl = (m as any).stlHost ?? \'\';'],
]);

const oldBoundary = "    'boundary ( walls { type wall; faces ( (0 3 2 1) (4 5 6 7) (0 1 5 4) (2 3 7 6) (1 2 6 5) (0 4 7 3) ); } );',";
const newBoundary = [
  "    'boundary',",
  "    '{',",
  "    '  inlet { type patch; faces ( (0 3 7 4) ); }',",
  "    '  outlet { type patch; faces ( (1 5 6 2) ); }',",
  "    '  walls { type wall; faces ( (0 1 2 3) (4 7 6 5) (0 4 5 1) (3 2 6 7) ); }',",
  "    '}',",
].join('\n');

patch('src/case/writer.ts', [
  ['const halfY = ((spec.geometry.boreMm + 2 * spec.geometry.wallMm) / 2000) * 1.5;',
   'const halfY = ((spec.geometry.outerRadiusMm ?? (spec.geometry.boreMm + 2 * spec.geometry.wallMm) / 2) / 1000) * 1.25;'],
  [oldBoundary, newBoundary],
  ["    '    walls { type zeroGradient; }',", "    '    walls { type zeroGradient; }',\n    '    model { type zeroGradient; }',"],
  ["    '    walls { type noSlip; }',", "    '    walls { type noSlip; }',\n    '    model { type noSlip; }',"],
  ['    `    walls { type fixedValue; value uniform ${spec.burst.ambientC + 273.15}; }`,', '    `    walls { type fixedValue; value uniform ${spec.burst.ambientC + 273.15}; }`,\n    `    model { type fixedValue; value uniform ${spec.burst.ambientC + 273.15}; }`,'],
]);

const snappy = [
  'castellatedMesh true;',
  'snap true;',
  'addLayers false;',
  '',
  'geometry',
  '{',
  '    model.stl',
  '    {',
  '        type triSurfaceMesh;',
  '        name model;',
  '    }',
  '}',
  '',
  'castellatedMeshControls',
  '{',
  '    maxLocalCells 4000000;',
  '    maxGlobalCells 8000000;',
  '    minRefinementCells 10;',
  '    maxLoadUnbalance 0.1;',
  '    nCellsBetweenLevels 2;',
  '    features ( );',
  '    refinementSurfaces',
  '    {',
  '        model',
  '        {',
  '            level (1 1);',
  '            patchInfo { type wall; }',
  '        }',
  '    }',
  '    resolveFeatureAngle 30;',
  '    refinementRegions { }',
  '    locationInMesh 0 0 0;',
  '    allowFreeStandingZoneFaces true;',
  '}',
  '',
  'snapControls',
  '{',
  '    nSmoothPatch 3;',
  '    tolerance 2.0;',
  '    nSolveIter 30;',
  '    nRelaxIter 5;',
  '}',
  '',
  'addLayersControls',
  '{',
  '    relativeSizes true;',
  '    layers { }',
  '    expansionRatio 1.2;',
  '    finalLayerThickness 0.3;',
  '    minThickness 0.1;',
  '    nGrow 0;',
  '    featureAngle 60;',
  '    slipFeatureAngle 30;',
  '    nRelaxIter 3;',
  '    nSmoothSurfaceNormals 1;',
  '    nSmoothNormals 3;',
  '    nSmoothThickness 10;',
  '    maxFaceThicknessRatio 0.5;',
  '    maxThicknessToMedialRatio 0.3;',
  '    minMedianAxisAngle 90;',
  '    nBufferCellsNoExtrude 0;',
  '    nLayerIter 50;',
  '}',
  '',
  'meshQualityControls',
  '{',
  '    maxNonOrtho 65;',
  '    maxBoundarySkewness 20;',
  '    maxInternalSkewness 4;',
  '    maxConcave 80;',
  '    minVol 1e-13;',
  '    minTetQuality 1e-30;',
  '    minArea -1;',
  '    minTwist 0.01;',
  '    minDeterminant 0.001;',
  '    minFaceWeight 0.02;',
  '    minVolRatio 0.01;',
  '    minTriangleTwist -1;',
  '    nSmoothScale 4;',
  '    errorReduction 0.75;',
  '}',
  '',
  'mergeTolerance 1e-6;',
].join('\n');

const writerAdd = [
  '',
  '  await backend.writeFile(\'system/snappyHexMeshDict\', [' + "'" + ']);',
].join('\n');

let w = readFileSync('src/case/writer.ts', 'utf8');
if (!w.includes('snappyHexMeshDict')) {
  const marker = "  await backend.writeFile('system/blockMeshDict', [";
  const dict = JSON.stringify(snappy);
  const inject = "  await backend.writeFile('system/snappyHexMeshDict', " + dict + ".split('\\\\n').join('\\\\n'));\n\n";
  w = w.replace(marker, inject + marker);
  writeFileSync('src/case/writer.ts', w);
  console.log('patched writer snappyHexMeshDict');
}
'@)
node scripts/_patch52.mjs
if ($LASTEXITCODE -ne 0) { throw 'patch failed' }
Remove-Item scripts\_patch52.mjs

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }
git add -A
git commit -m "feat: align the surface, inlet/outlet patches, snappyHexMesh dictionary"
git push
Write-Host 'done' -ForegroundColor Green
}
finally { Pop-Location }