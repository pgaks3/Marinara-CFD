import { createHash } from 'node:crypto';
import { createWriteStream, promises as fs } from 'node:fs';
import path from 'node:path';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';

export const MAX_BYTES = 2 * 1024 * 1024 * 1024;

export interface FetchProgress { received: number; total: number; }

/**
 * Downloads to .part and only renames on a checksum match, so an interrupted run
 * leaves nothing that looks complete. The expected hash comes from the
 * publisher's SHA256SUMS rather than a baked constant, so a rebuilt image does
 * not break installs with a stale pin.
 */
export async function fetchVerified(
  url: string, sumsUrl: string, dest: string, onProgress: (p: FetchProgress) => void,
): Promise<void> {
  const sums = await (await fetch(sumsUrl)).text();
  const name = path.basename(new URL(url).pathname);
  const line = sums.split('\n').find(l => l.trim().endsWith(name));
  if (!line) throw new Error(`${name} is not listed in SHA256SUMS`);
  const expected = line.trim().split(/\s+/)[0]!.toLowerCase();

  await fs.mkdir(path.dirname(dest), { recursive: true });
  const part = `${dest}.part`;

  const res = await fetch(url);
  if (!res.ok || !res.body) throw new Error(`download failed: ${res.status}`);
  const total = Number(res.headers.get('content-length') ?? 0);
  if (total > MAX_BYTES) throw new Error(`image is ${Math.round(total / 1048576)} MB, over the 2 GB cap`);

  const hash = createHash('sha256');
  let received = 0;
  const stream = Readable.fromWeb(res.body as any);
  stream.on('data', (c: Buffer) => { hash.update(c); received += c.length; onProgress({ received, total }); });

  await pipeline(stream, createWriteStream(part));

  const actual = hash.digest('hex');
  if (actual !== expected) {
    await fs.rm(part, { force: true });
    throw new Error(`checksum mismatch — expected ${expected.slice(0, 12)}, got ${actual.slice(0, 12)}`);
  }
  await fs.rename(part, dest);
}

export async function cached(dest: string): Promise<boolean> {
  try { return (await fs.stat(dest)).size > 0; } catch { return false; }
}
