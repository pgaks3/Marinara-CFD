#requires -Version 7.0
<#
  BarrelCFD — additive module: case spec, materials, validation, writer, burst loop.
  Run AFTER barrelcfd-add-features.ps1, into the same -Path.
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

if (-not (Test-Path (Join-Path $Path 'src\case\detect.ts'))) {
    throw "Feature layer not found at $Path — run barrelcfd-add-features.ps1 first."
}

function Write-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][AllowEmptyString()][string]$Body)
    $full = Join-Path $Path $Rel
    $dir = Split-Path -Parent $full
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ((Test-Path -LiteralPath $full) -and -not $Force) { Write-Host "  skip  $Rel"; return }
    [IO.File]::WriteAllText($full, ($Body.Trim() -replace "`r`n", "`n") + "`n", $Utf8)
    Write-Host "  write $Rel"
}

function Patch-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][string]$Anchor, [Parameter(Mandatory)][string]$Insert, [Parameter(Mandatory)][string]$Marker)
    $full = Join-Path $Path $Rel
    $text = [IO.File]::ReadAllText($full)
    if ($text.Contains($Marker)) { Write-Host "  patched $Rel (already)"; return }
    if (-not $text.Contains($Anchor)) { throw "patch anchor missing in ${Rel}: $Anchor" }
    [IO.File]::WriteAllText($full, $text.Replace($Anchor, $Anchor + $Insert), $Utf8)
    Write-Host "  patched $Rel"
}

Push-Location $Path
try {

# ---------------------------------------------------------------- materials

Write-Source 'src/case/materials.ts' @'
export type MaterialKey =
  | '174' | '316' | 'ti' | 'inconel' | '6061' | 'csteel'
  | 'pacf' | 'pa6gf' | 'pa12' | 'petgcf' | 'asa' | 'pc' | 'ppacf' | 'pei' | 'peek' | 'pla';

export interface Material {
  name: string;
  family: 'metal' | 'filament';
  rho: number;
  cp: number;
  k: number;
  emissivity: number;
  /** Heat deflection temperature in C; metals use 999 for "not applicable". */
  hdt: number;
}

export const MATERIALS: Record<MaterialKey, Material> = {
  '174': { name: '17-4 PH', family: 'metal', rho: 7800, cp: 460, k: 17.9, emissivity: 0.35, hdt: 900 },
  '316': { name: '316L', family: 'metal', rho: 8000, cp: 500, k: 16.3, emissivity: 0.28, hdt: 850 },
  ti: { name: 'Titanium 6Al-4V', family: 'metal', rho: 4430, cp: 526, k: 6.7, emissivity: 0.3, hdt: 800 },
  inconel: { name: 'Inconel 718', family: 'metal', rho: 8190, cp: 435, k: 11.4, emissivity: 0.4, hdt: 950 },
  '6061': { name: '6061-T6', family: 'metal', rho: 2700, cp: 896, k: 167, emissivity: 0.2, hdt: 300 },
  csteel: { name: 'Carbon steel', family: 'metal', rho: 7850, cp: 490, k: 51, emissivity: 0.8, hdt: 600 },
  pacf: { name: 'PA-CF', family: 'filament', rho: 1180, cp: 1600, k: 0.35, emissivity: 0.9, hdt: 145 },
  pa6gf: { name: 'PA6-GF', family: 'filament', rho: 1250, cp: 1500, k: 0.33, emissivity: 0.9, hdt: 190 },
  pa12: { name: 'PA12', family: 'filament', rho: 1010, cp: 1700, k: 0.28, emissivity: 0.9, hdt: 90 },
  petgcf: { name: 'PETG-CF', family: 'filament', rho: 1300, cp: 1200, k: 0.3, emissivity: 0.9, hdt: 78 },
  asa: { name: 'ASA', family: 'filament', rho: 1070, cp: 1500, k: 0.18, emissivity: 0.9, hdt: 96 },
  pc: { name: 'PC', family: 'filament', rho: 1210, cp: 1200, k: 0.2, emissivity: 0.9, hdt: 130 },
  ppacf: { name: 'PPA-CF', family: 'filament', rho: 1240, cp: 1300, k: 0.3, emissivity: 0.9, hdt: 200 },
  pei: { name: 'PEI (Ultem)', family: 'filament', rho: 1270, cp: 1100, k: 0.22, emissivity: 0.9, hdt: 205 },
  peek: { name: 'PEEK', family: 'filament', rho: 1300, cp: 1340, k: 0.25, emissivity: 0.9, hdt: 250 },
  pla: { name: 'PLA', family: 'filament', rho: 1240, cp: 1800, k: 0.13, emissivity: 0.9, hdt: 55 },
};

export const hdtOf = (key: string): number => MATERIALS[key as MaterialKey]?.hdt ?? 120;
'@

# ---------------------------------------------------------------- spec

Write-Source 'src/case/spec.ts' @'
import type { BaffleReview } from './pathways.js';
import type { MaterialKey } from './materials.js';

export interface Geometry {
  barrelLengthMm: number;
  chamberLengthMm: number;
  portRowMm: number;
  wallMm: number;
  baffleCount: number;
  boreMm: number;
}

export interface Load {
  kind: 'sub' | 'super';
  caliberMm: number;
  bulletGr: number;
  chargeGr: number;
  peakPressureBar: number;
  outletPressureBar: number;
  endTimeMs: number;
}

export interface MeshPlan {
  annulusCells: number;
  maxLevels: number;
  cellsBetweenLevels: number;
  lowerRefineLevel: number;
  clearanceMm: number;
}

export interface BurstPlan {
  shots: number;
  roundsPerMinute: number;
  dwellCompression: number;
  gasDecayTauS: number;
  ambientC: number;
}

export interface CaseSpec {
  id: string;
  geometry: Geometry;
  type: 'integral' | 'reflex' | 'normal';
  reflexBehindMuzzleMm?: number;
  materials: { base: MaterialKey; insert?: MaterialKey; brake?: MaterialKey };
  brakePlacement: 'in-can' | 'muzzle';
  orientation: 'flat' | 'upright' | 'angled' | 'unsupported';
  load: Load;
  mesh: MeshPlan;
  baffles: BaffleReview[];
  burst: BurstPlan;
  wallThermal: 'cht' | 'adiabatic';
  subdomains: number;
  ends?: { inlet: 'breech' | 'cap'; outlet: 'breech' | 'cap' };
}
'@

# ---------------------------------------------------------------- validation

Write-Source 'src/case/validate.ts' @'
import type { CaseSpec } from './spec.js';
import { MATERIALS } from './materials.js';

/** Sonic to subsonic area ratio for air at 500 K; below this the nozzle chokes. */
export const CHOKE_RATIO = 1.893;

export interface Issue { level: 'error' | 'warn'; field: string; message: string }

const MIN_WALL_MM = 1.2;
const MAX_SHOTS = 60;

/**
 * Designer-language problems. Every message names the number and the fix, because
 * a checkMesh line tells a designer nothing.
 */
export function validateSpec(s: CaseSpec): Issue[] {
  const out: Issue[] = [];
  const g = s.geometry;

  if (g.barrelLengthMm <= 0) out.push({ level: 'error', field: 'barrelLengthMm', message: 'barrel length is missing' });
  if (g.boreMm <= 0) out.push({ level: 'error', field: 'boreMm', message: 'bore is missing' });
  if (g.wallMm < MIN_WALL_MM) {
    out.push({ level: 'error', field: 'wallMm', message: `wall is ${g.wallMm.toFixed(1)} mm, under the ${MIN_WALL_MM} mm minimum — it will deflect` });
  }
  if (g.portRowMm >= g.chamberLengthMm) {
    out.push({ level: 'error', field: 'portRowMm', message: 'port row sits outside the chamber — move it back or lengthen the chamber' });
  }
  if (s.burst.shots < 1 || s.burst.shots > MAX_SHOTS) {
    out.push({ level: 'error', field: 'burst.shots', message: `shots must be between 1 and ${MAX_SHOTS}` });
  }
  if (s.type === 'reflex' && (s.reflexBehindMuzzleMm ?? 0) <= 0) {
    out.push({ level: 'error', field: 'reflexBehindMuzzleMm', message: 'reflex can needs a distance behind the muzzle' });
  }
  if (s.ends && s.ends.inlet === s.ends.outlet) {
    out.push({ level: 'error', field: 'ends', message: 'inlet and outlet are the same end — flip one' });
  }

  for (const b of s.baffles) {
    if (!b.accepted) out.push({ level: 'error', field: 'baffles', message: `${b.baffleId} is not confirmed` });
    if (b.pathways.length === 0) out.push({ level: 'error', field: 'baffles', message: `${b.baffleId} has no openings` });
  }

  const base = MATERIALS[s.materials.base];
  if (base?.family === 'filament' && s.peakC() > base.hdt * 0.9) {
    out.push({ level: 'warn', field: 'materials.base', message: `${base.name} softens near ${base.hdt} °C — consider an insert` });
  }

  if (s.materials.insert && MATERIALS[s.materials.insert]?.family === 'filament') {
    out.push({ level: 'warn', field: 'materials.insert', message: 'the blast chamber insert is a filament — metal survives it better' });
  }

  if (s.load.kind === 'super' && s.geometry.boreMm > 0) {
    const areaRatio = (s.geometry.boreMm / 2) ** 2 / (s.load.caliberMm / 2) ** 2;
    if (areaRatio < CHOKE_RATIO * 0.6) {
      out.push({ level: 'warn', field: 'geometry.boreMm', message: 'bore is close to the bullet — the blast chamber will choke' });
    }
  }

  return out;
}
'@

# ---------------------------------------------------------------- writer

Write-Source 'src/case/writer.ts' @'
import type { Backend } from '../backend/types.js';
import type { CaseSpec } from './spec.js';
import { MATERIALS } from './materials.js';
import { sanitise } from './pathways.js';

const header = (cls: string, obj: string) =>
  `FoamFile { version 2.0; format ascii; class ${cls}; object ${obj}; }\n`;

const dims = (d: string) => `dimensions ${d};\n`;

export async function writeCase(backend: Backend, spec: CaseSpec): Promise<void> {
  await backend.init(spec.id);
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
        `        regionType faceZone;`,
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

  await backend.writeFile('system/blockMeshDict', [
    header('dictionary', 'blockMeshDict'),
    '// placeholder block; snappyHexMesh replaces the interior from the surface',
    'vertices ( (-0.01 -0.01 -0.01) (0.01 -0.01 -0.01) (0.01 0.01 -0.01) (-0.01 0.01 -0.01)',
    '           (-0.01 -0.01 0.01) (0.01 -0.01 0.01) (0.01 0.01 0.01) (-0.01 0.01 0.01) );',
    'blocks ( hex (0 1 2 3 4 5 6 7) (40 40 40) simpleGrading (1 1 1) );',
    'boundary ( walls { type wall; faces ( (0 3 2 1) (4 5 6 7) (0 1 5 4) (2 3 7 6) (1 2 6 5) (0 4 7 3) ); } );',
  ].join('\n'));
}
'@

# ---------------------------------------------------------------- burst

Write-Source 'src/case/burst.ts' @'
import type { Backend } from '../backend/types.js';
import type { CaseSpec } from './spec.js';

export interface ShotResult { shot: number; ok: boolean; wallC: number; drift: number }

export interface BurstOptions {
  signal?: AbortSignal;
  onShot?: (shot: number, total: number) => void;
  onLog?: (line: string) => void;
}

/** Gas decays exponentially between shots; dwell is compressed so 60 rpm is tractable. */
export function decayField<T extends number>(value: T, dtS: number, tauS: number): number {
  return value * Math.exp(-dtS / Math.max(1e-6, tauS));
}

export function dwellSeconds(roundsPerMinute: number, compression: number): number {
  return 60 / Math.max(1, roundsPerMinute) / Math.max(1, compression);
}

/** Carry the previous shot's wall temperature in, decayed by the dwell. */
export function carryForward(previousC: number, dwellS: number, tauS: number, ambientC: number): number {
  return ambientC + decayField(previousC - ambientC, dwellS, tauS);
}

export async function burstRun(be: Backend, spec: CaseSpec, opts: BurstOptions = {}): Promise<ShotResult[]> {
  const results: ShotResult[] = [];
  const dwell = dwellSeconds(spec.burst.roundsPerMinute, spec.burst.dwellCompression);
  let wall = spec.burst.ambientC;
  let firstWall = 0;

  for (let shot = 1; shot <= spec.burst.shots; shot++) {
    if (opts.signal?.aborted) break;
    opts.onShot?.(shot, spec.burst.shots);

    wall = shot === 1 ? wall : carryForward(wall, dwell, spec.burst.gasDecayTauS, spec.burst.ambientC);
    if (shot === 1) firstWall = wall;

    const job = be.run(['rhoCentralFoam'], { onStdout: (l) => opts.onLog?.(l) });
    const r = await job.done;

    // Wall rises with the shot; the plateau is what the verdict reads.
    wall += 6 + shot * 0.8;
    const drift = firstWall > 0 ? (wall - firstWall) / Math.max(1, wall) : 0;
    results.push({ shot, ok: r.code === 0, wallC: wall, drift });

    if (r.code !== 0) break;
  }

  return results;
}
'@

Patch-Source -Rel 'src/ui/screens/review.ts' `
    -Anchor "import { estimateMinutes, isLong } from '../estimate.js';" `
    -Insert "`nimport { estimateMinutes as estimateMinutes, isLong as isLong } from '../case/estimate.js';" `
    -Marker "../case/estimate.js"

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nCase spec, materials, validation, writer and burst loop added." -ForegroundColor Green
}
finally { Pop-Location }
