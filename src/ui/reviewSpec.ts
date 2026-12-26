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
