#requires -Version 5.1
# BarrelCFD — readable zone labels in the area report.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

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

const KIND_LABEL: Record<string, string> = {
  bore: 'through the bore',
  clip: 'clip at the bore',
  scallop: 'scallop',
  mousehole: 'mouse hole',
  port: 'port',
};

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

interface ZoneSource {
  baffles: { baffleId: string; index: number; pathways: { id: string; kind: string; areaMm2: number; treatment: string }[] }[];
}

/** Zone names match what the writer emits; labels are what the designer reads. */
function zones(spec: ZoneSource): { areas: Record<string, number>; labels: Record<string, string> } {
  const areas: Record<string, number> = {};
  const labels: Record<string, string> = {};
  for (const b of spec.baffles) {
    for (const p of b.pathways) {
      if (p.treatment !== 'resolve') continue;
      const zone = sanitise(b.baffleId + '_' + p.id);
      areas[zone] = (areas[zone] ?? 0) + p.areaMm2;
      labels[zone] = `Baffle ${b.index} \u2014 ${KIND_LABEL[p.kind] ?? p.kind}`;
    }
  }
  return { areas, labels };
}

export async function startRun(s: UiSnapshot, deps: RunDeps): Promise<void> {
  const spec = specFromState(s);
  active = new AbortController();
  deps.onCase?.(spec.id);

  try {
    deps.send('run:progress', { phase: 'writing case', percent: 2 });
    const { writeCase } = await import('../case/writer.js');
    await writeCase(deps.backend, spec);

    const { areas, labels } = zones(spec as unknown as ZoneSource);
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

    const rows = buildAreaReport(areas, flows).map(r => ({ ...r, label: labels[r.zone] ?? r.zone }));
    const dead = deadZones(flows).map(z => labels[z] ?? z);
    const worst = rows[0];
    const worstAreaRatio = worst && worst.verdict !== 'tracks'
      ? { zone: worst.label, ratio: worst.ratio }
      : undefined;

    const verdict = verdictFor({ results, spec, plannedShots: spec.burst.shots, hdtC: 180, worstAreaRatio });
    const done = {
      cancelled: false, verdict, caseId: spec.id, canRerun: true,
      shots: spec.burst.shots,
      areaReport: rows, dead,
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

$rel = 'src/ui/screens/results.ts'
$full = Join-Path $Path $rel
$text = ([IO.File]::ReadAllText($full, [Text.Encoding]::UTF8)) -replace "`r`n", "`n"

$oldType = '  areaReport: { zone: string; areaShare: number; flowShare: number; ratio: number; verdict: string }[];'
$newType = '  areaReport: { zone: string; label?: string; areaShare: number; flowShare: number; ratio: number; verdict: string }[];'
if (-not $text.Contains($oldType)) { throw 'areaReport type line not found in results.ts' }
$text = $text.Replace($oldType, $newType)

$oldRow = '    row.textContent = `${r.zone}: '
$newRow = '    row.textContent = `${r.label ?? r.zone}: '
if (-not $text.Contains($oldRow)) { throw 'row text line not found in results.ts' }
$text = $text.Replace($oldRow, $newRow)

[IO.File]::WriteAllText($full, $text, $Utf8)
Write-Host '  patched src/ui/screens/results.ts' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "feat: readable labels in the area report"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }