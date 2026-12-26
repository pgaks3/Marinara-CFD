export type MaterialKey =
  | '174' | '316' | 'ti' | 'inconel' | '6061' | 'csteel'
  | 'pacf' | 'pa6gf' | 'pa12' | 'petgcf' | 'asa' | 'pc' | 'ppacf' | 'pei' | 'peek' | 'pla';

export interface Material {
  name: string;
  family: 'metal' | 'filament';
  rho: number;
  cp: number;
  k: number;
  emissivity: number;
  /** Heat deflection temperature in C; metals use 999 for "not applicable". */
  hdt: number;
}

export const MATERIALS: Record<MaterialKey, Material> = {
  '174': { name: '17-4 PH', family: 'metal', rho: 7800, cp: 460, k: 17.9, emissivity: 0.35, hdt: 900 },
  '316': { name: '316L', family: 'metal', rho: 8000, cp: 500, k: 16.3, emissivity: 0.28, hdt: 850 },
  ti: { name: 'Titanium 6Al-4V', family: 'metal', rho: 4430, cp: 526, k: 6.7, emissivity: 0.3, hdt: 800 },
  inconel: { name: 'Inconel 718', family: 'metal', rho: 8190, cp: 435, k: 11.4, emissivity: 0.4, hdt: 950 },
  '6061': { name: '6061-T6', family: 'metal', rho: 2700, cp: 896, k: 167, emissivity: 0.2, hdt: 300 },
  csteel: { name: 'Carbon steel', family: 'metal', rho: 7850, cp: 490, k: 51, emissivity: 0.8, hdt: 600 },
  pacf: { name: 'PA-CF', family: 'filament', rho: 1180, cp: 1600, k: 0.35, emissivity: 0.9, hdt: 145 },
  pa6gf: { name: 'PA6-GF', family: 'filament', rho: 1250, cp: 1500, k: 0.33, emissivity: 0.9, hdt: 190 },
  pa12: { name: 'PA12', family: 'filament', rho: 1010, cp: 1700, k: 0.28, emissivity: 0.9, hdt: 90 },
  petgcf: { name: 'PETG-CF', family: 'filament', rho: 1300, cp: 1200, k: 0.3, emissivity: 0.9, hdt: 78 },
  asa: { name: 'ASA', family: 'filament', rho: 1070, cp: 1500, k: 0.18, emissivity: 0.9, hdt: 96 },
  pc: { name: 'PC', family: 'filament', rho: 1210, cp: 1200, k: 0.2, emissivity: 0.9, hdt: 130 },
  ppacf: { name: 'PPA-CF', family: 'filament', rho: 1240, cp: 1300, k: 0.3, emissivity: 0.9, hdt: 200 },
  pei: { name: 'PEI (Ultem)', family: 'filament', rho: 1270, cp: 1100, k: 0.22, emissivity: 0.9, hdt: 205 },
  peek: { name: 'PEEK', family: 'filament', rho: 1300, cp: 1340, k: 0.25, emissivity: 0.9, hdt: 250 },
  pla: { name: 'PLA', family: 'filament', rho: 1240, cp: 1800, k: 0.13, emissivity: 0.9, hdt: 55 },
};

export const hdtOf = (key: string): number => MATERIALS[key as MaterialKey]?.hdt ?? 120;
