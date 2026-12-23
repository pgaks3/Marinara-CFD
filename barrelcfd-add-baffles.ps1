#requires -Version 7.0
<#
  BarrelCFD — additive module: baffle pathways, porous fallback, overview video.
  Run AFTER barrelcfd-bootstrap.ps1, into the same -Path.

  Usage:
    pwsh -ExecutionPolicy Bypass -File .\barrelcfd-add-baffles.ps1 -Path C:\dev\barrelcfd
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

if (-not (Test-Path (Join-Path $Path 'src\backend\types.ts'))) {
    throw "Base tree not found at $Path — run barrelcfd-bootstrap.ps1 first."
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

# ---------------------------------------------------------------- pathways

Write-Source 'src/case/pathways.ts' @'
export type Treatment = 'resolve' | 'porous' | 'lump';

export type PathKind = 'bore' | 'clip' | 'scallop' | 'mousehole' | 'port';

/** Where a path discharges. The designer picks this; the split only expresses it. */
export type Discharge = 'bore' | 'annulus' | 'bleed' | 'atmosphere';

export interface Pathway {
  id: string;
  kind: PathKind;
  /** Measured minimum width, mm. */
  widthMm: number;
  /** Measured area, mm^2. */
  areaMm2: number;
  plateThicknessMm: number;
  treatment: Treatment;
  discharge: Discharge;
  confirmed: boolean;
  /** Set on both halves when a path was split. */
  parentId?: string;
  /** Set when the user merged paths; members are retained for traceability. */
  mergedFrom?: string[];
}

export interface BaffleReview {
  baffleId: string;
  index: number;
  /** Detector confidence in this baffle as a whole. */
  confidence: 'high' | 'medium' | 'low';
  accepted: boolean;
  pathways: Pathway[];
}

export const RESOLVE_CELLS = 2;

export function pathwayStatus(p: Pathway, cellMm: number): { level: 'ok' | 'warn' | 'error'; message: string } {
  if (p.treatment === 'lump') return { level: 'ok', message: 'folded into the annulus, not measured' };
  if (p.treatment === 'porous') {
    return p.widthMm >= RESOLVE_CELLS * cellMm
      ? { level: 'warn', message: 'porous works, but this would resolve' }
      : { level: 'ok', message: 'porous pair with derived resistance' };
  }
  return p.widthMm >= RESOLVE_CELLS * cellMm
    ? { level: 'ok', message: 'resolved as internal faces, tagged for measurement' }
    : { level: 'error', message: `under ${RESOLVE_CELLS} cells — will seal` };
}

/** OpenFOAM word-safe id: no +, no spaces, capped. */
export function sanitise(id: string): string {
  return id.replace(/[^A-Za-z0-9_]/g, '_').slice(0, 60);
}
'@

# ---------------------------------------------------------------- porous derivation

Write-Source 'src/case/porous.ts' @'
import type { Pathway } from './pathways.js';

/** Sharp-edged orifice loss coefficient. Higher than 2 for ragged printed cuts. */
export const ORIFICE_K = 2.2;

/**
 * Darcy-Forchheimer coefficients for a thin plate.
 * dP = (1/2) rho u^2 K over thickness t maps to dP/L = D mu u + I (1/2) rho u^2,
 * so the viscous term is negligible and I = K / t. Units: D [1/m^2], I [1/m].
 */
export function coefficients(p: Pathway, k = ORIFICE_K): { D: number; I: number; length: number } {
  if (p.plateThicknessMm <= 0) throw new Error(`pathway ${p.id} has no thickness`);
  const length = p.plateThicknessMm / 1000;
  return { D: 1e5, I: k / length, length };
}

export function describe(p: Pathway): string {
  const { I, length } = coefficients(p);
  return `${p.id}: I=${I.toFixed(0)} 1/m over ${(length * 1000).toFixed(2)} mm (K=${ORIFICE_K})`;
}
'@

# ---------------------------------------------------------------- split / merge

Write-Source 'src/case/pathops.ts' @'
import type { BaffleReview, Discharge, Pathway } from './pathways.js';

export const SPLIT_TOLERANCE = 0.02;

export interface PathOpResult { baffles: BaffleReview[]; ok: boolean; message: string; }

function mapBaffle(baffles: BaffleReview[], id: string, fn: (b: BaffleReview) => BaffleReview): BaffleReview[] {
  return baffles.map(b => (b.baffleId === id ? fn(b) : b));
}

/** Split one pathway into parts by fraction. Fractions must sum to 1. */
export function splitPathway(
  baffles: BaffleReview[], baffleId: string, pathwayId: string, fractions: number[],
): PathOpResult {
  if (fractions.length < 2) return { baffles, ok: false, message: 'need at least two parts' };
  if (fractions.some(f => !Number.isFinite(f) || f <= 0)) return { baffles, ok: false, message: 'fractions must be positive' };
  const sum = fractions.reduce((a, b) => a + b, 0);
  if (Math.abs(sum - 1) > SPLIT_TOLERANCE) return { baffles, ok: false, message: `fractions sum to ${sum.toFixed(2)}` };

  let ok = false;
  const next = mapBaffle(baffles, baffleId, b => {
    const src = b.pathways.find(p => p.id === pathwayId);
    if (!src) return b;
    ok = true;
    const children: Pathway[] = fractions.map((f, i) => ({
      ...src,
      id: `${pathwayId}_${String.fromCharCode(97 + i)}`,
      areaMm2: src.areaMm2 * f,
      widthMm: src.widthMm,
      parentId: pathwayId,
      confirmed: false,
    }));
    return { ...b, accepted: false, pathways: b.pathways.flatMap(p => (p.id === pathwayId ? children : [p])) };
  });
  return { baffles: next, ok, message: ok ? `split into ${fractions.length} parts` : 'pathway not found' };
}

/** Merge two or more pathways. Discharge must match; width takes the minimum. */
export function mergePathways(baffles: BaffleReview[], baffleId: string, ids: string[]): PathOpResult {
  if (ids.length < 2) return { baffles, ok: false, message: 'need two pathways' };

  let ok = false;
  let message = '';
  const next = mapBaffle(baffles, baffleId, b => {
    const members = b.pathways.filter(p => ids.includes(p.id));
    if (members.length < 2) { message = 'pathway not found'; return b; }
    const discharge = members[0]!.discharge;
    if (members.some(m => m.discharge !== discharge)) { message = 'cannot merge across different discharges'; return b; }
    ok = true;
    message = 'merged';
    const merged: Pathway = {
      id: `merged_${members.map(m => m.id).join('+')}`.slice(0, 64),
      kind: members[0]!.kind,
      widthMm: Math.min(...members.map(m => m.widthMm)),
      areaMm2: members.reduce((s, m) => s + m.areaMm2, 0),
      plateThicknessMm: members[0]!.plateThicknessMm,
      treatment: members[0]!.treatment,
      discharge,
      mergedFrom: members.map(m => m.id),
      confirmed: false,
    };
    return {
      ...b, accepted: false,
      pathways: [...b.pathways.filter(p => !ids.includes(p.id)), merged],
    };
  });
  return { baffles: next, ok, message };
}

/** Total area per discharge route, for the honesty readout. */
export function byDischarge(baffles: BaffleReview[]): Record<Discharge, number> {
  const out: Record<Discharge, number> = { bore: 0, annulus: 0, bleed: 0, atmosphere: 0 };
  for (const b of baffles) for (const p of b.pathways) out[p.discharge] += p.areaMm2;
  return out;
}

/** Pathways that leave the baffle stack without passing the bore. */
export function bypassShare(baffles: BaffleReview[]): number {
  const d = byDischarge(baffles);
  const total = d.bore + d.annulus + d.bleed + d.atmosphere;
  return total > 0 ? (d.bleed + d.atmosphere) / total : 0;
}
'@

# ---------------------------------------------------------------- review model

Write-Source 'src/ui/reviewSpec.ts' @'
import type { BaffleReview } from '../case/pathways.js';
import { pathwayStatus } from '../case/pathways.js';

const LABEL: Record<string, string> = {
  bore: 'through the bore',
  clip: 'clip at the bore',
  scallop: 'scallop',
  mousehole: 'mouse hole',
  port: 'port',
};

export interface ReviewRow {
  id: string;
  title: string;
  subtitle: string;
  expanded: boolean;
  confidence: 'high' | 'medium' | 'low';
  accepted: boolean;
  blocking: string[];
  pathways: { id: string; label: string; widthMm: number; treatment: string; verdict: { level: string; message: string } }[];
}

export interface ReviewModel {
  rows: ReviewRow[];
  unconfirmed: number;
  canRun: boolean;
  banner: string | null;
}

/** Rows the designer has touched stay open, so the controls don't vanish under them. */
export function buildReview(baffles: BaffleReview[], cellMm: number, touched: string[] = []): ReviewModel {
  const rows: ReviewRow[] = baffles.map((b, i) => ({
    id: b.baffleId,
    title: `Baffle ${i + 1}`,
    subtitle: b.confidence === 'high' ? 'looks clear' : `${b.confidence} confidence — check it`,
    expanded: touched.includes(b.baffleId) || (b.confidence !== 'high' && !b.accepted),
    confidence: b.confidence,
    accepted: b.accepted || b.confidence === 'high',
    blocking: b.pathways.length === 0 ? ['no pathways — solid disc'] : [],
    pathways: b.pathways.map(p => ({
      id: p.id,
      label: LABEL[p.kind] ?? p.kind,
      widthMm: p.widthMm,
      treatment: p.treatment,
      verdict: pathwayStatus(p, cellMm),
    })),
  }));

  const unconfirmed = rows.filter(r => !r.accepted).length;
  const blocked = rows.some(r => r.blocking.length > 0);
  return {
    rows, unconfirmed, canRun: unconfirmed === 0 && !blocked,
    banner: blocked ? 'A baffle has no openings'
      : unconfirmed ? `${unconfirmed} baffle${unconfirmed === 1 ? '' : 's'} unconfirmed`
      : null,
  };
}
'@

# ---------------------------------------------------------------- overview video

Write-Source 'src/case/render.ts' @'
import { mkdir, readdir, rm } from 'node:fs/promises';
import path from 'node:path';
import type { Backend } from '../backend/types.js';

/** ffmpeg is provisioned into the distro; absence is not fatal, it just skips video. */
export async function hasFfmpeg(be: Backend): Promise<boolean> {
  const r = await be.run(['bash', '-lc', 'command -v ffmpeg']).done;
  return r.code === 0;
}

export interface Renderer {
  frames(shotDir: string, rel: string): Promise<void>;
  encode(shotDir: string, rel: string, out: string): Promise<{ ok: boolean; reason?: string }>;
  burst(rel: string, clips: string[], out: string): Promise<void>;
  pruneFrames(rel: string): Promise<void>;
}

export function createRenderer(be: Backend): Renderer {
  return {
    /** Keep only every Nth PNG; a 2000-frame shot is not worth encoding whole. */
    async frames(shotDir, rel) {
      await be.run(['bash', '-lc',
        `cd ${q(shotDir)} && i=0; for f in *.png; do i=$((i+1)); [ $((i % 4)) -ne 0 ] && rm -f "$f"; done`]).done;
      void rel;
    },
    async encode(shotDir, rel, out) {
      await mkdir(path.dirname(out), { recursive: true });
      const r = await be.run(['bash', '-lc',
        `cd ${q(shotDir)} && ffmpeg -y -framerate 24 -pattern_type glob -i '*.png' -vf scale=960:-2 -pix_fmt yuv420p ${q(out)}`]).done;
      return r.code === 0 ? { ok: true } : { ok: false, reason: r.stderr.slice(-300) };
    },
    /** Concatenate the per-shot clips into one over-shot overview. */
    async burst(rel, clips, out) {
      const list = `${rel}/burst/clips.txt`;
      await be.writeFile(list, clips.map(c => `file '${c}'`).join('\n') + '\n');
      await be.run(['bash', '-lc', `ffmpeg -y -f concat -safe 0 -i ${q(list)} -c copy ${q(out)}`]).done;
    },
    async pruneFrames(rel) {
      const dirs = await readdir(rel).catch(() => []);
      for (const d of dirs) {
        await be.run(['bash', '-lc', `find ${q(path.join(rel, d))} -name '*.png' -delete`]).done;
      }
    },
  };
}

const q = (s: string) => `'${s.replace(/'/g, `'\\''`)}'`;

export async function cleanDir(rel: string): Promise<void> {
  await rm(rel, { recursive: true, force: true });
}
'@

# ---------------------------------------------------------------- selftest

Write-Source 'src/case/baffles.selftest.ts' @'
import assert from 'node:assert/strict';
import { splitPathway, mergePathways, byDischarge, bypassShare } from './pathops.js';
import { coefficients } from './porous.js';
import { pathwayStatus, sanitise, type BaffleReview } from './pathways.js';

const path = (id: string, area: number, discharge: 'bore' | 'bleed' = 'bore') => ({
  id, kind: 'clip' as const, widthMm: 1.6, areaMm2: area, plateThicknessMm: 1.2,
  treatment: 'resolve' as const, discharge, confirmed: false,
});

const base = (): BaffleReview[] => [{
  baffleId: 'b1', index: 1, confidence: 'low', accepted: false,
  pathways: [path('p1', 10), path('p2', 5, 'bleed')],
}];

// split
const s = splitPathway(base(), 'b1', 'p1', [0.6, 0.4]);
assert.equal(s.ok, true);
assert.equal(s.baffles[0]!.pathways.length, 3);
assert.equal(s.baffles[0]!.pathways[0]!.areaMm2, 6);
assert.equal(s.baffles[0]!.accepted, false);

// bad fractions
assert.equal(splitPathway(base(), 'b1', 'p1', [0.5, 0.4]).ok, false);
assert.equal(splitPathway(base(), 'b1', 'p1', [Number.NaN, 1]).ok, false);

// merge
const m = mergePathways(base(), 'b1', ['p1', 'p2']);
assert.equal(m.ok, false, 'different discharges must not merge');
const m2 = mergePathways(base(), 'b1', ['p1', 'p1']);
assert.equal(m2.ok, false);

// discharge totals
const d = byDischarge(base());
assert.equal(d.bore, 10);
assert.equal(d.bleed, 5);
assert.equal(bypassShare(base()), 5 / 15);

// porous coefficients scale with thickness
const thick = coefficients({ ...path('p3', 1), plateThicknessMm: 2 });
const thin = coefficients({ ...path('p4', 1), plateThicknessMm: 1 });
assert.equal(thick.I, thin.I / 2);
assert.equal(thick.D, 1e5);

// resolution verdict
assert.equal(pathwayStatus({ ...path('p5', 1), widthMm: 0.4 }, 0.8).level, 'error');
assert.equal(pathwayStatus({ ...path('p6', 1), widthMm: 4 }, 0.8).level, 'ok');

// word-safe ids
assert.equal(sanitise('merged_p1+p2'), 'merged_p1_p2');
assert.ok(sanitise('x'.repeat(90)).length <= 60);

console.log('baffle verification selftest passed');
'@

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nBaffles, porous fallback and overview video added." -ForegroundColor Green
}
finally { Pop-Location }
