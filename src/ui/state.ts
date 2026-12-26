import type { BaffleReview, Discharge, Pathway } from '../case/pathways.js';
import { buildReview, type ReviewModel } from './reviewSpec.js';
import { splitPathway, mergePathways, byDischarge } from '../case/pathops.js';
import { acceptAll, reviewIssues, type VerifyIssue } from '../case/verify.js';

export interface UiState extends ReviewModel {
  selection: string[];
  discharge: Record<Discharge, number>;
  issues: VerifyIssue[];
  splitDraft: { baffleId: string; pathwayId: string; a: number; b: number } | null;
  message: string | null;
}

let baffles: BaffleReview[] = [];
let cellMm = 0.8;
let geometry: import('./specFromState.js').UiSnapshot['geometry'] = null;
let selection: string[] = [];
let splitDraft: UiState['splitDraft'] = null;
let message: string | null = null;
const touched: string[] = [];

export function load(list: BaffleReview[], cell: number, geo: typeof geometry = null): void {
  baffles = structuredClone(list);
  cellMm = cell;
  geometry = geo;
  selection = [];
  splitDraft = null;
  message = null;
  touched.length = 0;
}

export const geo = () => geometry;
export const all = () => baffles;

export function snapshot(): UiState {
  return {
    ...buildReview(baffles, cellMm, touched), selection, discharge: byDischarge(baffles),
    issues: reviewIssues(baffles, cellMm, 200), splitDraft, message,
  };
}

export function select(baffleId: string, pathwayId: string, additive: boolean): void {
  const key = `${baffleId}:${pathwayId}`;
  if (additive && selection.length === 1 && !selection.includes(key)) selection = [selection[0]!, key];
  else selection = selection.includes(key) ? selection.filter(k => k !== key) : [key];
  if (!touched.includes(baffleId)) touched.push(baffleId);
}

export function beginSplit(baffleId: string, pathwayId: string): void {
  splitDraft = { baffleId, pathwayId, a: 60, b: 40 };
}

export function setSplit(a: number): void {
  if (!splitDraft) return;
  splitDraft = { ...splitDraft, a, b: 100 - a };
}

export function cancelSplit(): void {
  splitDraft = null;
}

export function applySplit(): void {
  if (!splitDraft) return;
  const r = splitPathway(baffles, splitDraft.baffleId, splitDraft.pathwayId, [splitDraft.a / 100, splitDraft.b / 100]);
  message = r.message;
  if (r.ok) { baffles = r.baffles; splitDraft = null; }
}

export function applyMerge(): void {
  if (selection.length < 2) { message = 'pick two pathways on the same baffle'; return; }
  const [baffleId, pathwayId] = selection[0]!.split(':');
  const ids = selection.map(k => k.split(':')[1]!);
  if (selection.some(k => k.split(':')[0] !== baffleId)) { message = 'pathways must be on the same baffle'; return; }
  const r = mergePathways(baffles, baffleId!, ids);
  message = r.message;
  if (r.ok) { baffles = r.baffles; selection = []; splitDraft = null; void pathwayId; }
}

export function setTreatment(baffleId: string, pathwayId: string, treatment: Pathway['treatment']): void {
  baffles = baffles.map(b => b.baffleId !== baffleId ? b : {
    ...b, pathways: b.pathways.map(p => (p.id === pathwayId ? { ...p, treatment } : p)),
  });
}

export function accept(baffleId: string): void {
  baffles = baffles.map(b => (b.baffleId === baffleId ? { ...b, accepted: true } : b));
}

export function reject(baffleId: string): void {
  baffles = baffles.map(b => (b.baffleId === baffleId ? { ...b, accepted: false, confidence: 'low' } : b));
}

export function acceptEverything(): void {
  baffles = acceptAll(baffles);
}

export function restore(list: BaffleReview[]): void {
  baffles = structuredClone(list);
}
