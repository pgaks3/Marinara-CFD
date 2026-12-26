import type { Backend } from '../backend/types.js';
import type { CaseSpec } from './spec.js';
import { MATERIALS } from './materials.js';
import { sanitise } from './pathways.js';

const header = (cls: string, obj: string) =>
  `FoamFile { version 2.0; format ascii; class ${cls}; object ${obj}; }\n`;

const dims = (d: string) => `dimensions ${d};\n`;

export async function writeCase(backend: Backend, spec: CaseSpec): Promise<void> {
  await backend.init(spec.id);
  const ends = spec.ends ?? { inlet: 'breech' as const, outlet: 'cap' as const };
  await backend.writeFile('system/endMap', 'inlet ' + ends.inlet + ';\noutlet ' + ends.outlet + ';\ntwistIn ' + (spec.geometry.twistIn ?? 0) + ';\n');
  const base = MATERIALS[spec.materials.base];

  await backend.writeFile('system/controlDict', [
    header('dictionary', 'controlDict'),
    'application rhoCentralFoam;',
    'startFrom startTime;',
    'startTime 0;',
    `endTime ${spec.load.endTimeMs / 1000};`,
    'deltaT 1e-8;',
    'writeControl adjustableRunTime;',
    'writeInterval 2e-5;',
    'purgeWrite 0;',
    'writeFormat ascii;',
    '',
    'functions',
    '{',
    ...spec.baffles.flatMap((b) =>
      b.pathways.filter((p) => p.treatment === 'resolve').map((p) => [
        `    ${sanitise(b.baffleId + '_' + p.id)}`,
        '    {',
        '        type surfaceFieldValue;',
        '        libs ("libfieldFunctionObjects.so");',
        '        fields (phi);',
        '        regionType faceZone;',
        `        name ${sanitise(b.baffleId + '_' + p.id)};`,
        '        operation sum;',
        '    }',
      ].join('\n'))),
    '}',
  ].join('\n'));

  await backend.writeFile('system/fvSchemes', [
    header('dictionary', 'fvSchemes'),
    'ddtSchemes { default Euler; }',
    'gradSchemes { default Gauss linear; }',
    'divSchemes { default none; div(phi,e) Gauss upwind; div(phi,K) Gauss upwind; div(phi,U) Gauss upwind; }',
    'laplacianSchemes { default Gauss linear corrected; }',
    'interpolationSchemes { default linear; }',
    'snGradSchemes { default corrected; }',
  ].join('\n'));

  await backend.writeFile('system/fvSolution', [
    header('dictionary', 'fvSolution'),
    'solvers { "(p|p_rgh)" { solver GAMG; tolerance 1e-8; relTol 0.01; } "(U|e|T)" { solver smoothSolver; smoother GaussSeidel; tolerance 1e-9; relTol 0.01; } }',
    'PIMPLE { nOuterCorrectors 1; nCorrectors 2; nNonOrthogonalCorrectors 1; }',
  ].join('\n'));

  await backend.writeFile('constant/thermophysicalProperties', [
    header('dictionary', 'thermophysicalProperties'),
    'thermoType { type hePsiThermo; mixture pureMixture; transport const; thermo hConst; equationOfState perfectGas; specieSpecie hConstThermo; }',
    'mixture { specie { molWeight 28.9; } thermodynamic { Cp 1005; Hf 0; } transport { mu 1.8e-5; Pr 0.7; } }',
    `// wall: ${base.name}, rho ${base.rho}, k ${base.k}`,
  ].join('\n'));

  await backend.writeFile('0/p', [
    header('volScalarField', 'p'),
    dims('[1 -1 -2 0 0 0 0]'),
    'internalField uniform 101325;',
    'boundaryField',
    '{',
    '    inlet { type fixedValue; value uniform ' + (spec.load.peakPressureBar * 1e5).toFixed(0) + '; }',
    '    outlet { type zeroGradient; }',
    '    walls { type zeroGradient; }',
    '}',
  ].join('\n'));

  await backend.writeFile('0/U', [
    header('volVectorField', 'U'),
    dims('[0 1 -1 0 0 0 0]'),
    'internalField uniform (0 0 0);',
    'boundaryField',
    '{',
    '    inlet { type zeroGradient; }',
    '    outlet { type zeroGradient; }',
    '    walls { type noSlip; }',
    '}',
  ].join('\n'));

  await backend.writeFile('0/T', [
    header('volScalarField', 'T'),
    dims('[0 0 0 1 0 0 0]'),
    'internalField uniform 293;',
    'boundaryField',
    '{',
    '    inlet { type totalTemperature; T0 uniform 500; p0 uniform ' + (spec.load.peakPressureBar * 1e5).toFixed(0) + '; }',
    '    outlet { type zeroGradient; }',
    `    walls { type fixedValue; value uniform ${spec.burst.ambientC + 273.15}; }`,
    '}',
  ].join('\n'));

  // Background mesh sized to the part; snappyHexMesh carves the real shape out.
  const halfY = ((spec.geometry.boreMm + 2 * spec.geometry.wallMm) / 2000) * 1.5;
  const halfX = (spec.geometry.barrelLengthMm / 2000) * 1.15;
  const nx = Math.max(24, Math.round((halfX * 2) / 0.0015));
  const ny = Math.max(10, Math.round((halfY * 2) / 0.0015));
  const v = (x: number, y: number, z: number) => '(' + x.toFixed(5) + ' ' + y.toFixed(5) + ' ' + z.toFixed(5) + ')';
  await backend.writeFile('system/blockMeshDict', [
    header('dictionary', 'blockMeshDict'),
    'vertices ( ' + v(-halfX, -halfY, -halfY) + ' ' + v(halfX, -halfY, -halfY) + ' ' + v(halfX, halfY, -halfY) + ' ' + v(-halfX, halfY, -halfY),
    '           ' + v(-halfX, -halfY, halfY) + ' ' + v(halfX, -halfY, halfY) + ' ' + v(halfX, halfY, halfY) + ' ' + v(-halfX, halfY, halfY) + ' );',
    'blocks ( hex (0 1 2 3 4 5 6 7) (' + nx + ' ' + ny + ' ' + ny + ') simpleGrading (1 1 1) );',
    'boundary ( walls { type wall; faces ( (0 3 2 1) (4 5 6 7) (0 1 5 4) (2 3 7 6) (1 2 6 5) (0 4 7 3) ); } );',
  ].join('\n'));
}
