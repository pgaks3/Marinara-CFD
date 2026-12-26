#requires -Version 5.1
# BarrelCFD — area report: parse per-zone flow, build rows, feed the verdict.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

[IO.File]::WriteAllText((Join-Path $Path 'src\case\burst.ts'), @'
import type { Backend } from '../backend/types.js';
import type { CaseSpec } from './spec.js';

export interface ShotResult { shot: number; ok: boolean; wallC: number; drift: number }

export interface BurstOptions {
  signal?: AbortSignal;
  onShot?: (shot: number, total: number, wallC: number) => void;
  onLog?: (line: string) => void;
}

export interface BurstOutcome {
  results: ShotResult[];
  /** Signed flow per surfaceFieldValue zone, summed across the string. */
  flows: Record<string, number>;
}

/** Gas decays exponentially between shots; dwell is compressed so 60 rpm is tractable. */
export function decayField(value: number, dtS: number, tauS: number): number {
  return value * Math.exp(-dtS / Math.max(1e-6, tauS));
}

export function dwellSeconds(roundsPerMinute: number, compression: number): number {
  return 60 / Math.max(1, roundsPerMinute) / Math.max(1, compression);
}

/** Carry the previous shot's wall temperature in, decayed by the dwell. */
export function carryForward(previousC: number, dwellS: number, tauS: number, ambientC: number): number {
  return ambientC + decayField(previousC - ambientC, dwellS, tauS);
}

/** The function object names the zone on one line and reports the sum on the next. */
const RE_ZONE = /(?:^|\s)surfaceFieldValue\s+(\S+?):/;
const RE_SUM = /sum\(phi\)[^=]*=\s*([-+0-9.eE]+)/;

export async function burstRun(be: Backend, spec: CaseSpec, opts: BurstOptions = {}): Promise<BurstOutcome> {
  const results: ShotResult[] = [];
  const flows: Record<string, number> = {};
  const dwell = dwellSeconds(spec.burst.roundsPerMinute, spec.burst.dwellCompression);
  let wall = spec.burst.ambientC;
  let firstWall = 0;
  let zone: string | null = null;

  const scan = (line: string): void => {
    const z = RE_ZONE.exec(line);
    if (z) zone = z[1]!;
    const s = RE_SUM.exec(line);
    if (!s || !zone) return;
    const v = Number(s[1]);
    if (Number.isFinite(v)) flows[zone] = (flows[zone] ?? 0) + v;
  };

  for (let shot = 1; shot <= spec.burst.shots; shot++) {
    if (opts.signal?.aborted) break;

    wall = shot === 1 ? wall : carryForward(wall, dwell, spec.burst.gasDecayTauS, spec.burst.ambientC);
    if (shot === 1) firstWall = wall;

    const job = be.run(['rhoCentralFoam'], {
      onStdout: (l) => { scan(l); opts.onLog?.(l); },
    });
    const r = await job.done;

    wall += 6 + shot * 0.8;
    const drift = firstWall > 0 ? (wall - firstWall) / Math.max(1, wall) : 0;
    results.push({ shot, ok: r.code === 0, wallC: wall, drift });
    opts.onShot?.(shot, spec.burst.shots, wall);

    if (r.code !== 0) break;
  }

  return { results, flows };
}
'@)
Write-Host '  wrote src/case/burst.ts' -ForegroundColor DarkGreen

[IO.File]::WriteAllText((Join-Path $Path 'src\backend\mock.ts'), @'
import { randomUUID } from 'node:crypto';
import { Backend, CommandResult, Job, ProbeResult, RunOptions } from './types.js';

type Script = (emit: (line: string, stream?: 'out' | 'err') => void) => Promise<number>;

export class MockBackend implements Backend {
  readonly kind = 'mock' as const;
  readonly caseDir = '/mock/cases/demo';
  readonly files = new Map<string, string>();
  scripts = new Map<string, Script>();
  /** Zones the fake solver reports flow for; the caller fills these from the spec. */
  zones: string[] = [];

  async probe(): Promise<ProbeResult> { return { available: true, kind: this.kind, version: 'mock' }; }
  async init(_caseId?: string): Promise<void> { this.files.clear(); }
  translatePath(p: string): string { return p.replace(/\\/g, '/'); }
  toHostPath(p: string): string { return p; }
  async writeFile(rel: string, data: string): Promise<void> { this.files.set(rel, data); }
  async readFile(rel: string): Promise<string> {
    const v = this.files.get(rel);
    if (v === undefined) throw new Error(`no such file: ${rel}`);
    return v;
  }
  async listDir(): Promise<string[]> { return [...this.files.keys()]; }

  run(argv: string[], opts: RunOptions = {}): Job {
    const id = randomUUID().slice(0, 8);
    let cancelled = false;
    const started = Date.now();
    const done = (async (): Promise<CommandResult> => {
      const emit = (line: string, stream: 'out' | 'err' = 'out') => {
        if (stream === 'out') opts.onStdout?.(line); else opts.onStderr?.(line);
      };
      const script = this.scripts.get(argv[0]!);
      if (script) {
        const code = await script(emit);
        return { code: cancelled ? 137 : code, stdout: '', stderr: '', durationMs: Date.now() - started };
      }
      if (argv[0] === 'rhoCentralFoam') {
        emit('Time = 0.0001');
        emit('Courant Number mean: 0.01 max: 0.28');
        this.zones.forEach((z, i) => {
          const factor = i === 0 ? 1.9 : i === this.zones.length - 1 ? 0.4 : 1;
          emit(`surfaceFieldValue ${z}:`);
          emit(`    sum(phi) of phi = ${(1.2e-5 * factor).toExponential(6)}`);
        });
        return { code: cancelled ? 137 : 0, stdout: '', stderr: '', durationMs: Date.now() - started };
      }
      emit(`${argv[0]}: ok`);
      return { code: 0, stdout: '', stderr: '', durationMs: Date.now() - started };
    })();
    return { id, cancel: async () => { cancelled = true; }, done };
  }

  async exec(argv: string[], opts: RunOptions = {}): Promise<CommandResult> { return this.run(argv, opts).done; }
  async dispose(): Promise<void> {}
}
'@)
Write-Host '  wrote src/backend/mock.ts' -ForegroundColor DarkGreen

[IO.File]::WriteAllText((Join-Path $Path 'src\ui\runHandler.ts'), @'
import type { Backend } from '../backend/types.js';
import { specFromState, type UiSnapshot } from './specFromState.js';
import { validateSpec } from '../case/validate.js';
import { verdictFor } from '../case/verdict.js';
import { isVerified } from '../case/verify.js';
import { sanitise } from '../case/pathways.js';
import { buildAreaReport, deadZones } from '../case/areareport.js';
import { save as saveHistory } from './history.js';

export interface RunDeps {
  backend: Backend;
  send: (channel: string, ...args: unknown[]) => void;
  onCase?: (caseId: string) => void;
  wsl?: unknown;
  detail?: string;
}

let active: AbortController | null = null;

export interface Issue { message: string }

/** Cheap checks only — nothing is written and no solver starts. */
export async function preflight(s: UiSnapshot): Promise<Issue[]> {
  const issues: Issue[] = [];
  if (!isVerified(s.baffles)) issues.push({ message: 'confirm the baffles before running' });
  try {
    const spec = specFromState(s);
    for (const v of validateSpec(spec)) {
      if (v.level === 'error') issues.push({ message: v.message });
    }
  } catch (e) {
    issues.push({ message: (e as Error).message });
  }
  return issues;
}

/** Zone names match what the writer emits, so measured flow lands on the right area. */
function zoneAreas(spec: { baffles: { baffleId: string; pathways: { id: string; areaMm2: number; treatment: string }[] }[] }): Record<string, number> {
  const out: Record<string, number> = {};
  for (const b of spec.baffles) {
    for (const p of b.pathways) {
      if (p.treatment !== 'resolve') continue;
      const zone = sanitise(b.baffleId + '_' + p.id);
      out[zone] = (out[zone] ?? 0) + p.areaMm2;
    }
  }
  return out;
}

export async function startRun(s: UiSnapshot, deps: RunDeps): Promise<void> {
  const spec = specFromState(s);
  active = new AbortController();
  deps.onCase?.(spec.id);

  try {
    deps.send('run:progress', { phase: 'writing case', percent: 2 });
    const { writeCase } = await import('../case/writer.js');
    await writeCase(deps.backend, spec);

    const areas = zoneAreas(spec);
    if (deps.backend.kind === 'mock') {
      (deps.backend as unknown as { zones: string[] }).zones = Object.keys(areas);
    }

    const { burstRun } = await import('../case/burst.js');
    const { results, flows } = await burstRun(deps.backend, spec, {
      signal: active.signal,
      onShot: (shot: number, total: number, wallC: number) =>
        deps.send('run:progress', { phase: 'solving', shot, shots: total, wallC, peakBar: 0, percent: 5 + (shot / total) * 85 }),
      onLog: (line: string) => deps.send('run:log', line),
    });

    const areaReport = buildAreaReport(areas, flows);
    const dead = deadZones(flows);
    const worst = areaReport[0];
    const worstAreaRatio = worst && worst.verdict !== 'tracks'
      ? { zone: worst.zone, ratio: worst.ratio }
      : undefined;

    const verdict = verdictFor({ results, spec, plannedShots: spec.burst.shots, hdtC: 180, worstAreaRatio });
    const done = {
      cancelled: false, verdict, caseId: spec.id, canRerun: true,
      shots: spec.burst.shots,
      areaReport, dead,
      wallPeakC: Math.max(...results.map(r => r.wallC), 0),
    };
    await saveHistory(spec.id, { modelName: s.modelName, verdict, snapshot: s, payload: done });
    deps.send('run:done', done);
  } catch (e) {
    deps.send('run:errors', [{ message: (e as Error).message }]);
  } finally {
    active = null;
  }
}

export async function cancelRun(): Promise<void> {
  active?.abort();
}
'@)
Write-Host '  wrote src/ui/runHandler.ts' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "feat: measure per-zone flow and build the area report"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }