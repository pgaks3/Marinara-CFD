#requires -Version 7.0
<#
  BarrelCFD — additive module: case-side pieces, parser, verification, verdict, session, undo.
  Run AFTER barrelcfd-add-features.ps1, into the same -Path.

  Usage:
    pwsh -ExecutionPolicy Bypass -File .\barrelcfd-add-ui.ps1 -Path C:\dev\barrelcfd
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

Push-Location $Path
try {

# ---------------------------------------------------------------- STEP parser

Write-Source 'src/case/parse.py' @'
#!/usr/bin/env python3
"""STEP ingest: load, classify faces by CAD name, emit JSON on stdout.

Naming tokens drive role assignment: breech_face, cap_face, baffle_NN, ports_row,
can_outer, bore_surface. Unnamed faces are counted and lower confidence, never
guessed silently.
"""
import json
import sys

import gmsh

TOKENS = {
    'breech_face': ('breech', 'high'),
    'cap_face': ('cap', 'high'),
    'can_outer': ('outer', 'high'),
    'bore_surface': ('bore', 'high'),
    'ports_row': ('ports', 'medium'),
}

def classify(name):
    low = (name or '').lower()
    for token, (role, conf) in TOKENS.items():
        if token in low:
            return role, conf
    if low.startswith('baffle_'):
        return 'baffle', 'high'
    return 'unknown', 'low'

def main(path):
    gmsh.initialize()
    gmsh.option.setNumber('General.Terminal', 0)
    gmsh.model.add('ingest')
    gmsh.model.occ.importShapes(path)
    gmsh.model.occ.synchronize()

    faces = []
    unnamed = 0
    for dim, tag in gmsh.model.getEntities(2):
        name = gmsh.model.getEntityName(2, tag)
        role, conf = classify(name)
        if role == 'unknown':
            unnamed += 1
        bbox = gmsh.model.getBoundingBox(2, tag)
        faces.append({
            'tag': tag, 'role': role, 'name': name or '',
            'confidence': conf,
            'bbox': list(bbox),
            'area': gmsh.model.occ.getMass(2, tag),
        })

    length = max((f['bbox'][3] for f in faces), default=0) - min((f['bbox'][0] for f in faces), default=0)
    baffles = sorted({f['name'] for f in faces if f['role'] == 'baffle'})

    print(json.dumps({
        'faces': faces,
        'lengthMm': round(length, 3),
        'unnamedFaces': unnamed,
        'baffleNames': baffles,
        'hasBreech': any(f['role'] == 'breech' for f in faces),
        'hasCap': any(f['role'] == 'cap' for f in faces),
    }))
    gmsh.finalize()

if __name__ == '__main__':
    main(sys.argv[1])
'@

Write-Source 'src/case/parse.ts' @'
import type { Backend } from '../backend/types.js';
import type { BaffleReview } from './pathways.js';

export class ParseError extends Error {}

export interface ParsedModel {
  geometry: {
    barrelLengthMm: number;
    chamberLengthMm: number;
    portRowMm: number;
    wallMm: number;
    baffleCount: number;
  };
  baffles: BaffleReview[];
  confidence: 'high' | 'medium' | 'low';
  notes: string[];
  cellMm: number;
}

const CANDIDATE_CELLS = [0.4, 0.6, 0.8, 1.2];

/** Coarse cell size from the part length; a designer never picks this. */
function cellFor(lengthMm: number): number {
  return CANDIDATE_CELLS.find(c => lengthMm / c <= 4000) ?? 1.2;
}

export async function parseStep(backend: Backend, stepPath: string): Promise<ParsedModel> {
  const r = await backend.run(['python3', 'parse/parse.py', backend.translatePath(stepPath)]).done;
  if (r.code !== 0) throw new ParseError(r.stderr.trim().split('\n').pop() || 'could not read the STEP file');

  let raw: any;
  try { raw = JSON.parse(r.stdout); }
  catch { throw new ParseError('parser returned something that is not JSON'); }

  if (!raw.hasBreech || !raw.hasCap) {
    throw new ParseError('the file needs faces named breech_face and cap_face — one is missing');
  }

  const notes: string[] = [];
  if (raw.unnamedFaces) notes.push(`${raw.unnamedFaces} faces have no name and were skipped`);
  if (!raw.baffleNames.length) notes.push('no baffle_NN faces found — the can will be modelled empty');

  const baffles: BaffleReview[] = raw.baffleNames.map((name: string, i: number) => ({
    baffleId: name,
    index: i + 1,
    confidence: 'medium',
    accepted: false,
    pathways: [],
  }));

  return {
    geometry: {
      barrelLengthMm: raw.lengthMm,
      chamberLengthMm: Math.min(70, raw.lengthMm * 0.25),
      portRowMm: 12,
      wallMm: 2.5,
      baffleCount: baffles.length,
    },
    baffles,
    confidence: raw.unnamedFaces > raw.faces.length / 2 ? 'low' : notes.length ? 'medium' : 'high',
    notes,
    cellMm: cellFor(raw.lengthMm),
  };
}
'@

# ---------------------------------------------------------------- verification

Write-Source 'src/case/verify.ts' @'
import type { BaffleReview, Pathway } from './pathways.js';
import { pathwayStatus, openFraction } from './pathways.js';

export interface VerifyIssue { baffleId: string; severity: 'error' | 'warn'; message: string; }

export function needsReview(baffles: BaffleReview[]): BaffleReview[] {
  return baffles.filter(b => b.confidence !== 'high' || !b.accepted);
}

export function isVerified(baffles: BaffleReview[]): boolean {
  return baffles.length > 0 && baffles.every(b => b.accepted);
}

/**
 * Blocking problems. A sealed baffle silently turns a ported can into a straight
 * pipe, so it is an error, not a warning.
 */
export function reviewIssues(baffles: BaffleReview[], cellMm: number, plateAreaMm2: number): VerifyIssue[] {
  const out: VerifyIssue[] = [];
  for (const b of baffles) {
    if (!b.accepted) { out.push({ baffleId: b.baffleId, severity: 'error', message: 'not confirmed yet' }); continue; }
    if (b.pathways.length === 0) { out.push({ baffleId: b.baffleId, severity: 'error', message: 'no pathways — baffle will be a solid disc' }); continue; }
    for (const p of b.pathways) {
      const s = pathwayStatus(p, cellMm);
      if (s.level === 'error') out.push({ baffleId: b.baffleId, severity: 'error', message: `${p.id}: ${s.message}` });
      else if (s.level === 'warn') out.push({ baffleId: b.baffleId, severity: 'warn', message: `${p.id}: ${s.message}` });
    }
    const open = openFraction(b.pathways, plateAreaMm2);
    if (open < 0.02) out.push({ baffleId: b.baffleId, severity: 'error', message: `only ${(open * 100).toFixed(1)}% of the plate is open` });
  }
  return out;
}

export function applyTreatment(baffles: BaffleReview[], baffleId: string, pathwayId: string, treatment: Pathway['treatment']): BaffleReview[] {
  return baffles.map(b => b.baffleId !== baffleId ? b : {
    ...b, pathways: b.pathways.map(p => (p.id === pathwayId ? { ...p, treatment, confirmed: true } : p)),
  });
}

export function acceptAll(baffles: BaffleReview[]): BaffleReview[] {
  return baffles.map(b => ({ ...b, accepted: true, pathways: b.pathways.map(p => ({ ...p, confirmed: true })) }));
}
'@

# ---------------------------------------------------------------- estimate

Write-Source 'src/case/estimate.ts' @'
const CELLS_PER_SHOT: Record<string, number> = { draft: 180_000, standard: 420_000, high: 900_000 };
const MS_PER_MILLION_CELLS = 55;

export interface EstimateInput { detail: 'draft' | 'standard' | 'high'; burst: { shots: number } }

/** Rough wall-clock estimate, deliberately pessimistic on High. */
export function estimateMinutes(s: EstimateInput): number {
  const cells = CELLS_PER_SHOT[s.detail] ?? 420_000;
  const perShot = (cells / 1_000_000) * MS_PER_MILLION_CELLS;
  return Math.max(1, Math.round((perShot * s.burst.shots) / 60));
}

export function isLong(s: EstimateInput): boolean {
  return estimateMinutes(s) > 8 || s.burst.shots > 15;
}
'@

# ---------------------------------------------------------------- verdict

Write-Source 'src/case/verdict.ts' @'
export type VerdictLevel = 'good' | 'warn' | 'bad';

export interface Verdict { level: VerdictLevel; title: string; detail: string; }

/** Print-orientation derate on HDT, by how the part sits on the bed. */
export const ORIENTATION_DERATE: Record<string, number> = { flat: 1, upright: 0.9, angled: 0.72, unsupported: 0.55 };

export function effectiveHdt(hdtC: number, orientation: string): number {
  return hdtC * (ORIENTATION_DERATE[orientation] ?? 1);
}

export interface VerdictInput {
  results: { ok: boolean; wallC: number; drift: number; valveRatio?: number }[];
  spec: { materials: { base: string }; orientation: string; load: { kind: 'sub' | 'super' } };
  hdtC: number;
  plannedShots: number;
  worstAreaRatio?: { zone: string; ratio: number };
}

/**
 * Order matters: a failed shot outranks everything, then softening, then margin,
 * then drift, then valve behaviour. First match wins.
 */
export function verdictFor(v: VerdictInput): Verdict {
  const failed = v.results.findIndex(r => !r.ok);
  if (failed >= 0) {
    return { level: 'bad', title: `Shot ${failed + 1} did not converge`, detail: 'The solver stopped early. Drop to Draft detail or shorten the shot.' };
  }

  const hdt = effectiveHdt(v.hdtC, v.spec.orientation);
  const peak = Math.max(...v.results.map(r => r.wallC));

  if (peak >= hdt) {
    return { level: 'bad', title: 'Wall exceeds its softening point', detail: `Peak ${peak.toFixed(0)} °C against a derated limit of ${hdt.toFixed(0)} °C. Fewer shots, slower cadence or a metal insert.` };
  }
  if (peak >= hdt * 0.85) {
    return { level: 'warn', title: 'Close to the softening point', detail: `Peak ${peak.toFixed(0)} °C against ${hdt.toFixed(0)} °C. Fine for one string, not for a long one.` };
  }
  if (v.results.length < v.plannedShots) {
    return { level: 'warn', title: 'Run stopped before the planned shots', detail: `${v.results.length} of ${v.plannedShots} completed.` };
  }

  const drift = Math.max(...v.results.map(r => r.drift));
  if (drift > 0.15) {
    return { level: 'warn', title: 'Flow drifts as the can heats', detail: `Flow changed ${(drift * 100).toFixed(0)}% across the string — hot gas is taking a different route.` };
  }

  if (v.worstAreaRatio && (v.worstAreaRatio.ratio > 1.6 || v.worstAreaRatio.ratio < 0.62)) {
    return { level: 'warn', title: `${v.worstAreaRatio.zone} flows unlike its area`, detail: `Measured ${v.worstAreaRatio.ratio.toFixed(2)}× the area share. Check for a short-circuit.` };
  }

  return { level: 'good', title: 'Looks healthy', detail: `Peak wall ${peak.toFixed(0)} °C against a ${hdt.toFixed(0)} °C limit, no flow drift.` };
}
'@

# ---------------------------------------------------------------- session + undo

Write-Source 'src/ui/session.ts' @'
let pending: unknown = null;

export const session = {
  save(snapshot: unknown): void { pending = structuredClone(snapshot); },
  take(): unknown { const s = pending; pending = null; return s; },
  peek(): unknown { return pending; },
  clear(): void { pending = null; },
};
'@

Write-Source 'src/ui/undo.ts' @'
const WINDOW_MS = 10_000;
let held: { at: number; value: unknown } | null = null;

/** One-level undo that expires, so a stale state can't be restored by accident. */
export function stash(value: unknown): void {
  held = { at: Date.now(), value: structuredClone(value) };
}

export function take(): unknown | null {
  if (!held) return null;
  const fresh = Date.now() - held.at <= WINDOW_MS;
  const v = held.value;
  held = null;
  return fresh ? v : null;
}

export function available(): boolean {
  return !!held && Date.now() - held.at <= WINDOW_MS;
}
'@

# ---------------------------------------------------------------- state

Write-Source 'src/ui/state.ts' @'
import type { BaffleReview, Discharge, Pathway } from '../case/pathways.js';
import { buildReview, type ReviewModel } from './reviewSpec.js';
import { splitPathway, mergePathways, byDischarge } from '../case/pathops.js';
import { acceptAll, reviewIssues, type VerifyIssue } from '../case/verify.js';

export interface UiState extends ReviewModel {
  selection: string[];
  discharge: Record<Discharge, number>;
  issues: VerifyIssue[];
  splitDraft: { baffleId: string; pathwayId: string; a: number; b: number } | null;
  message: string | null;
}

let baffles: BaffleReview[] = [];
let cellMm = 0.8;
let geometry: import('./specFromState.js').UiSnapshot['geometry'] = null;
let selection: string[] = [];
let splitDraft: UiState['splitDraft'] = null;
let message: string | null = null;
const touched: string[] = [];

export function load(list: BaffleReview[], cell: number, geo: typeof geometry = null): void {
  baffles = structuredClone(list);
  cellMm = cell;
  geometry = geo;
  selection = [];
  splitDraft = null;
  message = null;
  touched.length = 0;
}

export const geo = () => geometry;
export const all = () => baffles;

export function snapshot(): UiState {
  return {
    ...buildReview(baffles, cellMm, touched), selection, discharge: byDischarge(baffles),
    issues: reviewIssues(baffles, cellMm, 200), splitDraft, message,
  };
}

export function select(baffleId: string, pathwayId: string, additive: boolean): void {
  const key = `${baffleId}:${pathwayId}`;
  if (additive && selection.length === 1 && !selection.includes(key)) selection = [selection[0]!, key];
  else selection = selection.includes(key) ? selection.filter(k => k !== key) : [key];
  if (!touched.includes(baffleId)) touched.push(baffleId);
}

export function beginSplit(baffleId: string, pathwayId: string): void {
  splitDraft = { baffleId, pathwayId, a: 60, b: 40 };
}

export function setSplit(a: number): void {
  if (!splitDraft) return;
  splitDraft = { ...splitDraft, a, b: 100 - a };
}

export function applySplit(): void {
  if (!splitDraft) return;
  const r = splitPathway(baffles, splitDraft.baffleId, splitDraft.pathwayId, [splitDraft.a / 100, splitDraft.b / 100]);
  message = r.message;
  if (r.ok) { baffles = r.baffles; splitDraft = null; }
}

export function applyMerge(): void {
  if (selection.length < 2) { message = 'pick two pathways on the same baffle'; return; }
  const [baffleId, pathwayId] = selection[0]!.split(':');
  const ids = selection.map(k => k.split(':')[1]!);
  if (selection.some(k => k.split(':')[0] !== baffleId)) { message = 'pathways must be on the same baffle'; return; }
  const r = mergePathways(baffles, baffleId!, ids);
  message = r.message;
  if (r.ok) { baffles = r.baffles; selection = []; splitDraft = null; void pathwayId; }
}

export function setTreatment(baffleId: string, pathwayId: string, treatment: Pathway['treatment']): void {
  baffles = baffles.map(b => b.baffleId !== baffleId ? b : {
    ...b, pathways: b.pathways.map(p => (p.id === pathwayId ? { ...p, treatment } : p)),
  });
}

export function accept(baffleId: string): void {
  baffles = baffles.map(b => (b.baffleId === baffleId ? { ...b, accepted: true } : b));
}

export function reject(baffleId: string): void {
  baffles = baffles.map(b => (b.baffleId === baffleId ? { ...b, accepted: false, confidence: 'low' } : b));
}

export function acceptEverything(): void {
  baffles = acceptAll(baffles);
}

export function restore(list: BaffleReview[]): void {
  baffles = structuredClone(list);
}
'@

# ---------------------------------------------------------------- spec from state

Write-Source 'src/ui/specFromState.ts' @'
import type { CaseSpec } from '../case/spec.js';
import type { BaffleReview } from '../case/pathways.js';

export class SpecError extends Error {}

export type Detail = 'draft' | 'standard' | 'high';

export interface UiSnapshot {
  modelPath: string | null;
  modelName: string | null;
  geometry: { barrelLengthMm: number; chamberLengthMm: number; portRowMm: number; wallMm: number; baffleCount: number; boreMm?: number } | null;
  type: 'integral' | 'reflex' | 'normal';
  cartridge: string | null;
  material: string | null;
  detail: Detail;
  shots: number;
  subdomains: number;
  orientation: 'flat' | 'upright' | 'angled' | 'unsupported';
  insert: string | null;
  brake: string | null;
  brakePlacement: 'in-can' | 'muzzle';
  wallThermal: 'cht' | 'adiabatic';
  baffles: BaffleReview[];
  burst: { shots: number; roundsPerMinute: number; dwellCompression: number; gasDecayTauS: number; ambientC: number };
  reflexBehindMuzzleMm?: number;
}

export const PRESETS: Record<string, { caliberMm: number; bulletGr: number; chargeGr: number; peakPressureBar: number; kind: 'sub' | 'super' }> = {
  '9x19-sub': { caliberMm: 9.01, bulletGr: 147, chargeGr: 4.1, peakPressureBar: 1400, kind: 'sub' },
  '45acp-sub': { caliberMm: 11.43, bulletGr: 230, chargeGr: 5.0, peakPressureBar: 1200, kind: 'sub' },
  '556-super': { caliberMm: 5.56, bulletGr: 62, chargeGr: 24, peakPressureBar: 3800, kind: 'super' },
  '308-super': { caliberMm: 7.82, bulletGr: 168, chargeGr: 44, peakPressureBar: 4150, kind: 'super' },
};

const Q: Record<Detail, { cpb: number; lvl: number; gap: number; lo: number; clr: number }> = {
  draft: { cpb: 6, lvl: 1, gap: 2, lo: 0.05, clr: 2.0 },
  standard: { cpb: 12, lvl: 2, gap: 2, lo: 0.02, clr: 1.0 },
  high: { cpb: 20, lvl: 3, gap: 1, lo: 0.01, clr: 0.45 },
};

const req = <T>(v: T | null | undefined, m: string): T => {
  if (v === null || v === undefined) throw new SpecError(m);
  return v;
};

export function specFromState(s: UiSnapshot): CaseSpec {
  const g = req(s.geometry, 'no geometry — load a model first');
  const preset = req(s.cartridge ? PRESETS[s.cartridge] : null, 'choose a cartridge');
  const material = req(s.material, 'choose a material');
  const q = Q[s.detail];
  if (s.type !== 'normal' && g.portRowMm >= g.chamberLengthMm) throw new SpecError('port row sits outside the chamber');

  return {
    id: `case_${Date.now()}`,
    geometry: { ...g, boreMm: preset.caliberMm },
    type: s.type,
    ...(s.type === 'reflex' ? { reflexBehindMuzzleMm: s.reflexBehindMuzzleMm ?? 150 } : {}),
    materials: { base: material, ...(s.insert ? { insert: s.insert } : {}), ...(s.brake ? { brake: s.brake } : {}) },
    brakePlacement: s.brakePlacement,
    orientation: s.orientation,
    load: {
      kind: preset.kind, caliberMm: preset.caliberMm, bulletGr: preset.bulletGr, chargeGr: preset.chargeGr,
      peakPressureBar: preset.peakPressureBar, outletPressureBar: 1.013, endTimeMs: 2.5,
    },
    mesh: { annulusCells: q.cpb, maxLevels: q.lvl, cellsBetweenLevels: q.gap, lowerRefineLevel: q.lo, clearanceMm: q.clr },
    baffles: s.baffles,
    burst: { ...s.burst, shots: s.shots },
    wallThermal: s.wallThermal,
    subdomains: s.subdomains,
  };
}
'@

# ---------------------------------------------------------------- verdict selftest

Write-Source 'src/case/verdict.selftest.ts' @'
import assert from 'node:assert/strict';
import { verdictFor, effectiveHdt, ORIENTATION_DERATE } from './verdict.js';

const spec = { materials: { base: 'pacf' }, orientation: 'flat', load: { kind: 'sub' as const } };
const shot = (wallC: number, ok = true, drift = 0) => ({ ok, wallC, drift });

// failure outranks heat
assert.equal(verdictFor({ results: [shot(400, false)], spec, hdtC: 180, plannedShots: 1 }).level, 'bad');

// softening
assert.equal(verdictFor({ results: [shot(200)], spec, hdtC: 180, plannedShots: 1 }).level, 'bad');
assert.equal(verdictFor({ results: [shot(160)], spec, hdtC: 180, plannedShots: 1 }).level, 'warn');

// short run
assert.equal(verdictFor({ results: [shot(60)], spec, hdtC: 180, plannedShots: 3 }).level, 'warn');

// drift
assert.equal(verdictFor({ results: [shot(60, true, 0.2)], spec, hdtC: 180, plannedShots: 1 }).level, 'warn');

// clean
assert.equal(verdictFor({ results: [shot(60)], spec, hdtC: 180, plannedShots: 1 }).level, 'good');

// orientation derates the limit
assert.equal(effectiveHdt(100, 'upright'), 100 * ORIENTATION_DERATE.upright!);
assert.ok(effectiveHdt(100, 'unsupported') < effectiveHdt(100, 'flat'));

console.log('verdict selftest passed');
'@

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nParser, verification, verdict and state added." -ForegroundColor Green
}
finally { Pop-Location }
