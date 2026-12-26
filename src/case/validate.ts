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
  if (g.twistIn !== undefined && (g.twistIn < 1 || g.twistIn > 20)) {
    out.push({ level: 'warn', field: 'twistIn', message: 'a twist of 1:' + g.twistIn + ' is unusual — check it' });
  }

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
  if (base?.family === 'filament' && s.burst.ambientC + 250 > base.hdt * 0.9) {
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
