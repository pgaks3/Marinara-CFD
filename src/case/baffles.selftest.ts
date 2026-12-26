import assert from 'node:assert/strict';
import { splitPathway, mergePathways, byDischarge, bypassShare } from './pathops.ts';
import { coefficients } from './porous.ts';
import { pathwayStatus, sanitise, type BaffleReview } from './pathways.ts';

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
