#requires -Version 7.0
<#
  BarrelCFD — additive module: plenums, venturis, Tesla detection, reverse pass, area report.
  Run AFTER barrelcfd-add-baffles.ps1, into the same -Path.

  Usage:
    pwsh -ExecutionPolicy Bypass -File .\barrelcfd-add-features.ps1 -Path C:\dev\barrelcfd
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

if (-not (Test-Path (Join-Path $Path 'src\case\pathways.ts'))) {
    throw "Baffle layer not found at $Path — run barrelcfd-add-baffles.ps1 first."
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

Push-Location $Path
try {

# ---------------------------------------------------------------- detection

Write-Source 'src/case/detect.ts' @'
export type FeatureKind = 'plenum' | 'venturi' | 'tesla';

export interface DetectedFeature {
  id: string;
  kind: FeatureKind;
  confidence: 'high' | 'medium' | 'low';
  accepted: boolean;
  /** plenum: volume mm^3. venturi: throat width. tesla: lobe count. */
  metric: number;
  /** venturi only: contraction ratio across the throat. */
  areaRatio?: number;
  /** tesla only: forward/reverse effective area. A diode is well above 1. */
  asymmetry?: number;
  positionMm: number;
}

/** Axial cross-section profile, sampled between baffles. */
export function axialProfile(areas: number[]): number[] {
  return [...areas];
}

/** A contraction that recovers: a local minimum with larger sections either side. */
export function findVenturi(profile: number[], mmPerSample: number): DetectedFeature | null {
  for (let i = 2; i < profile.length - 2; i++) {
    const a = profile[i]!;
    const before = Math.max(profile[i - 1]!, profile[i - 2]!);
    const after = Math.max(profile[i + 1]!, profile[i + 2]!);
    if (a < before * 0.66 && a < after * 0.66) {
      const ratio = Math.sqrt((before + after) / 2 / a);
      return {
        id: `venturi_${i}`,
        kind: 'venturi',
        confidence: ratio >= 1.6 ? 'high' : 'medium',
        accepted: false,
        metric: Math.sqrt(a),
        areaRatio: ratio,
        positionMm: i * mmPerSample,
      };
    }
  }
  return null;
}

/** Plenum: a wide section bounded by two narrow ones, judged by volume not width. */
export function findPlenum(profile: number[], mmPerSample: number): DetectedFeature | null {
  for (let i = 2; i < profile.length - 2; i++) {
    const a = profile[i]!;
    const before = profile[i - 2]!;
    const after = profile[i + 2]!;
    if (a > before * 1.8 && a > after * 1.8) {
      const volume = a * mmPerSample * 3;
      return {
        id: `plenum_${i}`,
        kind: 'plenum',
        confidence: volume > 900 ? 'high' : 'low',
        accepted: false,
        metric: volume,
        positionMm: i * mmPerSample,
      };
    }
  }
  return null;
}

/** Tesla: repeated asymmetric lobes; only the ratio decides, not the shape name. */
export function findTesla(lobeCount: number, forwardArea: number, reverseArea: number, positionMm: number): DetectedFeature | null {
  if (lobeCount < 2) return null;
  const asymmetry = forwardArea / Math.max(1e-9, reverseArea);
  return {
    id: 'tesla_1',
    kind: 'tesla',
    confidence: asymmetry >= 1.5 ? 'high' : asymmetry >= 1.2 ? 'medium' : 'low',
    accepted: false,
    metric: lobeCount,
    asymmetry,
    positionMm,
  };
}

export function describeFeature(f: DetectedFeature): string {
  switch (f.kind) {
    case 'venturi': return `venturi at ${f.positionMm.toFixed(1)} mm, contraction ${f.areaRatio?.toFixed(1)}×`;
    case 'plenum': return `plenum at ${f.positionMm.toFixed(1)} mm, about ${Math.round(f.metric)} mm³`;
    case 'tesla': return `tesla stack, ${f.metric} lobes, ${f.asymmetry?.toFixed(1)}× asymmetry`;
  }
}

/** Tesla stacks need the reverse pass; nothing else does. */
export function needsReverse(features: DetectedFeature[]): boolean {
  return features.some(f => f.kind === 'tesla' && f.accepted);
}
'@

# ---------------------------------------------------------------- reverse pass

Write-Source 'src/case/reverse.ts' @'
import type { Backend } from '../backend/types.js';

export interface ReversePlan { sourceDir: string; targetDir: string; reason: string; }

/**
 * Swap the inlet and outlet dictionary blocks by walking braces, so nested
 * entries inside either block survive the move.
 */
export function swapBoundaryBlocks(text: string): string {
  const blocks = new Map<string, string>();
  for (const name of ['inlet', 'outlet']) {
    const at = text.indexOf(`    ${name}\n    {`);
    if (at < 0) continue;
    let depth = 0;
    let i = text.indexOf('{', at);
    const start = at;
    for (; i < text.length; i++) {
      if (text[i] === '{') depth++;
      else if (text[i] === '}') { depth--; if (depth === 0) { i++; break; } }
    }
    blocks.set(name, text.slice(start, i));
  }
  if (blocks.size !== 2) return text;

  let out = text.replace(blocks.get('inlet')!, '\u0000A\u0000');
  out = out.replace(blocks.get('outlet')!, blocks.get('inlet')!);
  out = out.replace('\u0000A\u0000', blocks.get('outlet')!);
  return out;
}

export function planReverse(forwardDir: string): ReversePlan {
  return {
    sourceDir: forwardDir,
    targetDir: forwardDir.replace(/_fwd$/, '_rev'),
    reason: 'direction-dependent loss — reverse pass required',
  };
}

/** Copy the forward case, swap inlet/outlet in p and U, and mark it. */
export async function applyReverse(backend: Backend, plan: ReversePlan): Promise<void> {
  const copy = await backend.run(['cp', '-a', plan.sourceDir, plan.targetDir]).done;
  if (copy.code !== 0) throw new Error(`reverse copy failed: ${copy.stderr}`);

  for (const field of ['p', 'U', 'T']) {
    let text: string;
    try { text = await backend.readFile(`${plan.targetDir}/0/${field}`); }
    catch { continue; }
    await backend.writeFile(`${plan.targetDir}/0/${field}`, swapBoundaryBlocks(text));
  }
  await backend.writeFile(`${plan.targetDir}/REVERSE`, `${plan.reason}\nforward: ${plan.sourceDir}\n`);
}
'@

# ---------------------------------------------------------------- diode

Write-Source 'src/case/diode.ts' @'
export interface DiodeResult { forwardShare: number; reverseShare: number; ratio: number; }

/** ratio > 1 means the path resists the reverse direction. */
export function diodeRatio(forwardShare: number, reverseShare: number): DiodeResult {
  const ratio = forwardShare / Math.max(1e-9, reverseShare);
  return { forwardShare, reverseShare, ratio };
}

export function describeDiode(r: DiodeResult): string {
  if (r.ratio >= 1.8) return `diode works — ${r.ratio.toFixed(1)}× more flow forward than back`;
  if (r.ratio >= 1.25) return `weak diode — only ${r.ratio.toFixed(1)}× forward bias`;
  return `effectively symmetric — ${r.ratio.toFixed(2)}×, geometry is not acting as a valve`;
}
'@

# ---------------------------------------------------------------- plenum clearance

Write-Source 'src/case/plenum.ts' @'
export interface Plenum {
  id: string;
  volumeMm3: number;
  openingCount: number;
  positionMm: number;
}

/** Smallest dimension of an equal-volume cube, as a stand-in for cavity width. */
export function characteristicWidth(volumeMm3: number): number {
  return Math.cbrt(volumeMm3);
}

/**
 * Clearance must put at least three cells across the narrowest dimension.
 * A plenum squeezed to one cell becomes a pressure reservoir with no transport.
 */
export function clearanceFor(p: Plenum, cellsAcross = 3): number {
  return characteristicWidth(p.volumeMm3) / cellsAcross;
}

/** Openings per unit surface: many small holes behave like a screen, not a chamber. */
export function isChamberLike(p: Plenum): boolean {
  return characteristicWidth(p.volumeMm3) > 6 && p.openingCount <= 4;
}
'@

# ---------------------------------------------------------------- area report

Write-Source 'src/case/areareport.ts' @'
export interface AreaRow {
  zone: string;
  areaShare: number;
  flowShare: number;
  ratio: number;
  verdict: 'under' | 'over' | 'tracks';
}

const BAND = 0.25;

/** Flow share against area share. Area is the prior; this is the measurement. */
export function buildAreaReport(
  zoneAreas: Record<string, number>, zoneFlows: Record<string, number>,
): AreaRow[] {
  const areaTotal = Object.values(zoneAreas).reduce((a, b) => a + b, 0) || 1;
  const flowTotal = Object.values(zoneFlows).reduce((a, b) => a + Math.abs(b), 0) || 1;

  return Object.keys(zoneAreas).map((zone) => {
    const areaShare = zoneAreas[zone]! / areaTotal;
    const flowShare = Math.abs(zoneFlows[zone] ?? 0) / flowTotal;
    const ratio = flowShare / Math.max(1e-9, areaShare);
    const verdict: AreaRow['verdict'] = ratio > 1 + BAND ? 'under' : ratio < 1 - BAND ? 'over' : 'tracks';
    return { zone, areaShare, flowShare, ratio, verdict };
  }).sort((a, b) => Math.abs(Math.log(b.ratio)) - Math.abs(Math.log(a.ratio)));
}

export function toCsv(rows: AreaRow[]): string {
  const head = 'zone,areaShare,flowShare,ratio,verdict';
  return [head, ...rows.map(r => [r.zone, r.areaShare.toFixed(4), r.flowShare.toFixed(4), r.ratio.toFixed(3), r.verdict].join(','))].join('\n') + '\n';
}

/** Worst row wins the headline; the report is only useful when it contradicts the areas. */
export function headline(rows: AreaRow[]): string {
  const worst = rows[0];
  if (!worst) return 'no measured zones';
  if (worst.verdict === 'tracks') return 'flow follows the areas closely — geometry behaves as drawn';
  return `${worst.zone} ${worst.verdict === 'under' ? 'flows more' : 'flows less'} than its area (${worst.ratio.toFixed(2)}×)`;
}

/** Zones with essentially no flow are usually sealed by the mesh, not by design. */
export function deadZones(flows: Record<string, number>, floor = 1e-6): string[] {
  const total = Object.values(flows).reduce((a, b) => a + Math.abs(b), 0);
  if (total <= 0) return Object.keys(flows);
  return Object.keys(flows).filter(z => Math.abs(flows[z] ?? 0) / total < floor);
}
'@

# ---------------------------------------------------------------- selftest

Write-Source 'src/case/features.selftest.ts' @'
import assert from 'node:assert/strict';
import { findVenturi, findPlenum, findTesla, needsReverse, describeFeature } from './detect.js';
import { swapBoundaryBlocks } from './reverse.js';
import { diodeRatio, describeDiode } from './diode.js';
import { buildAreaReport, headline, deadZones, toCsv } from './areareport.js';
import { clearanceFor, isChamberLike } from './plenum.js';

// venturi needs a recovery on both sides
assert.equal(findVenturi([10, 10, 3, 10, 10], 1)?.kind, 'venturi');
assert.equal(findVenturi([10, 9, 8, 7, 6], 1), null);

// plenum needs width, not just a bump
assert.equal(findPlenum([2, 2, 9, 9, 2, 2], 1)?.kind, 'plenum');

// tesla only counts if asymmetric
assert.equal(findTesla(3, 10, 10, 5)?.confidence, 'low');
assert.equal(needsReverse([{ ...findTesla(3, 10, 4, 5)!, accepted: true }]), true);
assert.equal(needsReverse([{ ...findTesla(3, 10, 4, 5)!, accepted: false }]), false);
assert.ok(describeFeature(findTesla(3, 10, 4, 5)!).includes('tesla'));

// reverse swaps both blocks and keeps nested entries
const dict = 'boundaryField\n{\n    inlet\n    {\n        type fixedValue;\n        value uniform 1;\n    }\n    outlet\n    {\n        type zeroGradient;\n    }\n}\n';
const swapped = swapBoundaryBlocks(dict);
assert.ok(swapped.indexOf('zeroGradient') < swapped.indexOf('fixedValue'));
assert.ok(swapped.includes('value uniform 1'));

// diode thresholds
assert.ok(describeDiode(diodeRatio(10, 4)).includes('diode works'));
assert.ok(describeDiode(diodeRatio(10, 9)).includes('symmetric'));

// area report orders by worst deviation and flags both directions
const rows = buildAreaReport({ a: 50, b: 50 }, { a: 90, b: 10 });
assert.equal(rows[0]!.zone, 'a');
assert.equal(rows[0]!.verdict, 'under');
assert.equal(rows[1]!.verdict, 'over');
assert.ok(headline(rows).includes('flows more'));
assert.ok(toCsv(rows).startsWith('zone,areaShare'));
assert.deepEqual(deadZones({ a: 1, b: 0 }), ['b']);

// plenum clearance keeps three cells across the narrow axis
assert.ok(clearanceFor({ id: 'p', volumeMm3: 27000, openingCount: 2, positionMm: 0 }) >= 3);
assert.equal(isChamberLike({ id: 'p', volumeMm3: 27000, openingCount: 2, positionMm: 0 }), true);

console.log('feature selftest passed');
'@

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nFeature detection, reverse pass and area report added." -ForegroundColor Green
}
finally { Pop-Location }
