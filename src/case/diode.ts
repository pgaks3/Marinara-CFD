export interface DiodeResult { forwardShare: number; reverseShare: number; ratio: number; }

/** ratio > 1 means the path resists the reverse direction. */
export function diodeRatio(forwardShare: number, reverseShare: number): DiodeResult {
  const ratio = forwardShare / Math.max(1e-9, reverseShare);
  return { forwardShare, reverseShare, ratio };
}

export function describeDiode(r: DiodeResult): string {
  if (r.ratio >= 1.8) return `diode works — ${r.ratio.toFixed(1)}× more flow forward than back`;
  if (r.ratio >= 1.25) return `weak diode — only ${r.ratio.toFixed(1)}× forward bias`;
  return `effectively symmetric — ${r.ratio.toFixed(2)}×, geometry is not acting as a valve`;
}
