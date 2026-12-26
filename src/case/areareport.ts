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
