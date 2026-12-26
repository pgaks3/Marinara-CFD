export type FeatureKind = 'plenum' | 'venturi' | 'tesla';

export interface DetectedFeature {
  id: string;
  kind: FeatureKind;
  confidence: 'high' | 'medium' | 'low';
  accepted: boolean;
  /** plenum: volume mm^3. venturi: throat width. tesla: lobe count. */
  metric: number;
  /** venturi only: contraction ratio across the throat. */
  areaRatio?: number;
  /** tesla only: forward/reverse effective area. A diode is well above 1. */
  asymmetry?: number;
  positionMm: number;
}

/** Axial cross-section profile, sampled between baffles. */
export function axialProfile(areas: number[]): number[] {
  return [...areas];
}

/** A contraction that recovers: a local minimum with larger sections either side. */
export function findVenturi(profile: number[], mmPerSample: number): DetectedFeature | null {
  for (let i = 2; i < profile.length - 2; i++) {
    const a = profile[i]!;
    const before = Math.max(profile[i - 1]!, profile[i - 2]!);
    const after = Math.max(profile[i + 1]!, profile[i + 2]!);
    if (a < before * 0.66 && a < after * 0.66) {
      const ratio = Math.sqrt((before + after) / 2 / a);
      return {
        id: `venturi_${i}`,
        kind: 'venturi',
        confidence: ratio >= 1.6 ? 'high' : 'medium',
        accepted: false,
        metric: Math.sqrt(a),
        areaRatio: ratio,
        positionMm: i * mmPerSample,
      };
    }
  }
  return null;
}

/** Plenum: a wide section bounded by two narrow ones, judged by volume not width. */
export function findPlenum(profile: number[], mmPerSample: number): DetectedFeature | null {
  for (let i = 2; i < profile.length - 2; i++) {
    const a = profile[i]!;
    const before = profile[i - 2]!;
    const after = profile[i + 2]!;
    if (a > before * 1.8 && a > after * 1.8) {
      const volume = a * mmPerSample * 3;
      return {
        id: `plenum_${i}`,
        kind: 'plenum',
        confidence: volume > 900 ? 'high' : 'low',
        accepted: false,
        metric: volume,
        positionMm: i * mmPerSample,
      };
    }
  }
  return null;
}

/** Tesla: repeated asymmetric lobes; only the ratio decides, not the shape name. */
export function findTesla(lobeCount: number, forwardArea: number, reverseArea: number, positionMm: number): DetectedFeature | null {
  if (lobeCount < 2) return null;
  const asymmetry = forwardArea / Math.max(1e-9, reverseArea);
  return {
    id: 'tesla_1',
    kind: 'tesla',
    confidence: asymmetry >= 1.5 ? 'high' : asymmetry >= 1.2 ? 'medium' : 'low',
    accepted: false,
    metric: lobeCount,
    asymmetry,
    positionMm,
  };
}

export function describeFeature(f: DetectedFeature): string {
  switch (f.kind) {
    case 'venturi': return `venturi at ${f.positionMm.toFixed(1)} mm, contraction ${f.areaRatio?.toFixed(1)}×`;
    case 'plenum': return `plenum at ${f.positionMm.toFixed(1)} mm, about ${Math.round(f.metric)} mm³`;
    case 'tesla': return `tesla stack, ${f.metric} lobes, ${f.asymmetry?.toFixed(1)}× asymmetry`;
  }
}

/** Tesla stacks need the reverse pass; nothing else does. */
export function needsReverse(features: DetectedFeature[]): boolean {
  return features.some(f => f.kind === 'tesla' && f.accepted);
}
