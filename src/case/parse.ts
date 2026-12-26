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
    outerRadiusMm: number;
  };
  baffles: BaffleReview[];
  confidence: 'high' | 'medium' | 'low';
  notes: string[];
  cellMm: number;
  stlPath: string | null;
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
  if (raw.inferredBaffles) notes.push('baffles were guessed from thin faces - check each one');
  if (raw.inferredEnds) notes.push('the ends were guessed from the extremes - check the direction');
  if (raw.unnamedFaces) notes.push(`${raw.unnamedFaces} faces have no name and were skipped`);
  if (!raw.baffleNames.length) notes.push('no baffle_NN faces found — the can will be modelled empty');

  // Every baffle starts as a plain bore hole; the designer splits it if the shape differs.
  const NOMINAL_BORE_MM = 9;
  const borePath = (i: number) => ({
    id: `p${i}`,
    kind: 'bore' as const,
    widthMm: NOMINAL_BORE_MM,
    areaMm2: (Math.PI / 4) * NOMINAL_BORE_MM ** 2,
    plateThicknessMm: 1.2,
    treatment: 'resolve' as const,
    discharge: 'bore' as const,
    confirmed: false,
  });

  const baffles: BaffleReview[] = raw.baffleNames.map((name: string, i: number) => ({
    baffleId: name,
    index: i + 1,
    confidence: 'medium',
    accepted: false,
    pathways: [borePath(i + 1)],
  }));
  notes.push('each baffle got a 9 mm bore opening â€” split it if the shape differs');

  return {
    geometry: {
      barrelLengthMm: raw.lengthMm,
      chamberLengthMm: Math.min(70, raw.lengthMm * 0.25),
      portRowMm: 12,
      wallMm: 2.5,
      baffleCount: baffles.length,
      outerRadiusMm: raw.radiusMm,
    },
    baffles,
    confidence: raw.unnamedFaces > raw.faces.length / 2 ? 'low' : notes.length ? 'medium' : 'high',
    notes,
    cellMm: cellFor(raw.lengthMm),
    stlPath: raw.stl ?? null,
  };
}
