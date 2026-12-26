import type { Backend } from '../backend/types.js';

export interface ReversePlan { sourceDir: string; targetDir: string; reason: string; }

/**
 * Swap the inlet and outlet dictionary blocks by walking braces, so nested
 * entries inside either block survive the move.
 */
export function swapBoundaryBlocks(text: string): string {
  const blocks = new Map<string, string>();
  for (const name of ['inlet', 'outlet']) {
    const at = text.indexOf(`    ${name}\n    {`);
    if (at < 0) continue;
    let depth = 0;
    let i = text.indexOf('{', at);
    const start = at;
    for (; i < text.length; i++) {
      if (text[i] === '{') depth++;
      else if (text[i] === '}') { depth--; if (depth === 0) { i++; break; } }
    }
    blocks.set(name, text.slice(start, i));
  }
  if (blocks.size !== 2) return text;

  let out = text.replace(blocks.get('inlet')!, '\u0000A\u0000');
  out = out.replace(blocks.get('outlet')!, blocks.get('inlet')!);
  out = out.replace('\u0000A\u0000', blocks.get('outlet')!);
  return out;
}

export function planReverse(forwardDir: string): ReversePlan {
  return {
    sourceDir: forwardDir,
    targetDir: forwardDir.replace(/_fwd$/, '_rev'),
    reason: 'direction-dependent loss — reverse pass required',
  };
}

/** Copy the forward case, swap inlet/outlet in p and U, and mark it. */
export async function applyReverse(backend: Backend, plan: ReversePlan): Promise<void> {
  const copy = await backend.run(['cp', '-a', plan.sourceDir, plan.targetDir]).done;
  if (copy.code !== 0) throw new Error(`reverse copy failed: ${copy.stderr}`);

  for (const field of ['p', 'U', 'T']) {
    let text: string;
    try { text = await backend.readFile(`${plan.targetDir}/0/${field}`); }
    catch { continue; }
    await backend.writeFile(`${plan.targetDir}/0/${field}`, swapBoundaryBlocks(text));
  }
  await backend.writeFile(`${plan.targetDir}/REVERSE`, `${plan.reason}\nforward: ${plan.sourceDir}\n`);
}
