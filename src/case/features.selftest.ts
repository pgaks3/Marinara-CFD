import assert from 'node:assert/strict';
import { findVenturi, findPlenum, findTesla, needsReverse, describeFeature } from './detect.ts';
import { swapBoundaryBlocks } from './reverse.ts';
import { diodeRatio, describeDiode } from './diode.ts';
import { buildAreaReport, headline, deadZones, toCsv } from './areareport.ts';
import { clearanceFor, isChamberLike } from './plenum.ts';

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
assert.equal(rows[0]!.zone, 'b');
assert.equal(rows[0]!.verdict, 'over');
assert.equal(rows[1]!.verdict, 'under');
assert.ok(headline(rows).includes('flows less'));
assert.ok(toCsv(rows).startsWith('zone,areaShare'));
assert.deepEqual(deadZones({ a: 1, b: 0 }), ['b']);

// plenum clearance keeps three cells across the narrow axis
assert.ok(clearanceFor({ id: 'p', volumeMm3: 27000, openingCount: 2, positionMm: 0 }) >= 3);
assert.equal(isChamberLike({ id: 'p', volumeMm3: 27000, openingCount: 2, positionMm: 0 }), true);

console.log('feature selftest passed');
