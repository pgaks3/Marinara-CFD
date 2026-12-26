import assert from 'node:assert/strict';
import { verdictFor, effectiveHdt, ORIENTATION_DERATE } from './verdict.ts';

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
