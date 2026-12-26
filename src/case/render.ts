import { mkdir, readdir, rm } from 'node:fs/promises';
import path from 'node:path';
import type { Backend } from '../backend/types.js';

/** ffmpeg is provisioned into the distro; absence is not fatal, it just skips video. */
export async function hasFfmpeg(be: Backend): Promise<boolean> {
  const r = await be.run(['bash', '-lc', 'command -v ffmpeg']).done;
  return r.code === 0;
}

export interface Renderer {
  frames(shotDir: string, rel: string): Promise<void>;
  encode(shotDir: string, rel: string, out: string): Promise<{ ok: boolean; reason?: string }>;
  burst(rel: string, clips: string[], out: string): Promise<void>;
  pruneFrames(rel: string): Promise<void>;
}

export function createRenderer(be: Backend): Renderer {
  return {
    /** Keep only every Nth PNG; a 2000-frame shot is not worth encoding whole. */
    async frames(shotDir, rel) {
      await be.run(['bash', '-lc',
        `cd ${q(shotDir)} && i=0; for f in *.png; do i=$((i+1)); [ $((i % 4)) -ne 0 ] && rm -f "$f"; done`]).done;
      void rel;
    },
   async encode(shotDir, _rel, out) {
      await mkdir(path.dirname(out), { recursive: true });
      const r = await be.run(['bash', '-lc',
        `cd ${q(shotDir)} && ffmpeg -y -framerate 24 -pattern_type glob -i '*.png' -vf scale=960:-2 -pix_fmt yuv420p ${q(out)}`]).done;
      return r.code === 0 ? { ok: true } : { ok: false, reason: r.stderr.slice(-300) };
    },
    /** Concatenate the per-shot clips into one over-shot overview. */
    async burst(rel, clips, out) {
      const list = `${rel}/burst/clips.txt`;
      await be.writeFile(list, clips.map(c => `file '${c}'`).join('\n') + '\n');
      await be.run(['bash', '-lc', `ffmpeg -y -f concat -safe 0 -i ${q(list)} -c copy ${q(out)}`]).done;
    },
    async pruneFrames(rel) {
      const dirs = await readdir(rel).catch(() => []);
      for (const d of dirs) {
        await be.run(['bash', '-lc', `find ${q(path.join(rel, d))} -name '*.png' -delete`]).done;
      }
    },
  };
}

const q = (s: string) => `'${s.replace(/'/g, `'\\''`)}'`;

export async function cleanDir(rel: string): Promise<void> {
  await rm(rel, { recursive: true, force: true });
}
