import type { DonePayload } from './screens/results.js';
import type { BaffleReview } from '../case/pathways.js';

export interface LoadedModel {
  name: string;
  path: string;
  stlUrl: string;
  cellMm: number;
  confidence: 'high' | 'medium' | 'low';
  notes: string[];
  geometry: {
    barrelLengthMm: number;
    chamberLengthMm: number;
    portRowMm: number;
    wallMm: number;
    baffleCount: number;
  };
  baffles: BaffleReview[];
}

declare global {
  /** The screens use `$()` for brevity; inputs need value/disabled through it. */
  interface HTMLElement {
    value: string;
    disabled: boolean;
  }

  interface Window {
    cfd: {
      pickModel(): Promise<string | null>;
      requestRun(snapshot: unknown): Promise<{ ok: boolean; errors: { message: string }[] }>;
      cancel(): Promise<void>;
      preflight(): Promise<unknown>;
      begin(): Promise<{ ok: boolean }>;
      historyPayload(): Promise<DonePayload | null>;
      listHistory(): Promise<{ caseId: string; modelName: string | null; verdict: { title: string } }[]>;
      openHistory(id: string): Promise<void>;
      removeHistory(id: string): Promise<void>;
      rerun(id: string): Promise<{ ok: boolean }>;
      pendingRestore(): Promise<unknown>;
      diagnostics(): Promise<string>;
      onModelLoaded(cb: (model: LoadedModel, cellMm: number) => void): void;
      onBanner(cb: (message: string | null) => void): void;
      onRestore(cb: (snapshot: unknown) => void): void;
      onProgress(cb: (progress: Record<string, unknown>) => void): void;
      onLog(cb: (line: string) => void): void;
      onDone(cb: (payload: DonePayload) => void): void;
      onRunErrors(cb: (errors: { message: string }[]) => void): void;
      onHelpDone(cb: (message: string) => void): void;
    };
    setup: {
      start(): Promise<void>;
      reboot(): Promise<void>;
      finish(): void;
      uninstall(): Promise<unknown>;
      diagnostics(): Promise<string>;
      copyDetails(text: string): Promise<void>;
      onProgress(cb: (progress: { stage: string; message: string; percent: number }) => void): void;
      onError(cb: (message: string, stage: string, detail: string) => void): void;
      onReboot(cb: () => void): void;
      onResume(cb: (stage: string, reboots: number) => void): void;
      onFailed(cb: (failure: { stage: string; message: string; detail: string; next: string }) => void): void;
    };
  }
}

export {};
