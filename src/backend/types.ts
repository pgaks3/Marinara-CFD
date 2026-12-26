export type BackendKind = 'wsl' | 'bluecfd' | 'mock';

export interface ProbeResult {
  available: boolean;
  kind: BackendKind;
  version?: string;
  solverPath?: string;
  reason?: string;
}

export interface RunOptions {
  env?: Record<string, string>;
  timeoutMs?: number;
  stdin?: string;
  onStdout?: (line: string) => void;
  onStderr?: (line: string) => void;
}

export interface CommandResult {
  code: number;
  stdout: string;
  stderr: string;
  durationMs: number;
}

export interface Job {
  readonly id: string;
  cancel(): Promise<void>;
  readonly done: Promise<CommandResult>;
}

export interface Backend {
  readonly kind: BackendKind;
  /** Absolute path, backend-side, of the directory holding this case. */
  readonly caseDir: string;
  probe(): Promise<ProbeResult>;
  /** Create the case directory and make it the active cwd. */
  init(caseId: string): Promise<void>;
  translatePath(hostPath: string): string;
  toHostPath(backendPath: string): string;
  writeFile(rel: string, data: string): Promise<void>;
  readFile(rel: string): Promise<string>;
  listDir(rel: string): Promise<string[]>;
  run(argv: string[], opts?: RunOptions): Job;
  exec(argv: string[], opts?: RunOptions): Promise<CommandResult>;
  dispose(): Promise<void>;
}

export class BackendUnavailableError extends Error {
  constructor(readonly kind: BackendKind, message: string) {
    super(`[${kind}] ${message}`);
  }
}

export class CasePathError extends Error {}

/** Only these may appear in a case id; also blocks traversal. */
export const CASE_ID_RE = /^[a-z0-9][a-z0-9_-]{0,63}$/;

export function assertCaseId(id: string): void {
  if (!CASE_ID_RE.test(id)) throw new CasePathError(`invalid case id: ${id}`);
}

/** Reject absolute paths and `..` so relative writes cannot escape the case. */
export function assertRelPath(rel: string): void {
  if (rel.startsWith('/') || /^[A-Za-z]:/.test(rel)) throw new CasePathError(`not relative: ${rel}`);
  const parts = rel.split('/');
  if (parts.includes('..')) throw new CasePathError(`traversal in: ${rel}`);
}
