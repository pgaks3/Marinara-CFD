import { copyFileSync, mkdirSync, readdirSync } from 'node:fs';
import path from 'node:path';

const pairs = [
  ['src/ui/screens', 'dist/ui/screens', ['.html']],
  ['src/case', 'dist/case', ['.py']],
  ['src/provision', 'dist/provision', ['.sh']],
];

for (const [from, to, exts] of pairs) {
  mkdirSync(to, { recursive: true });
  for (const name of readdirSync(from)) {
    if (!exts.some((e) => name.endsWith(e))) continue;
    copyFileSync(path.join(from, name), path.join(to, name));
  }
}
import { existsSync } from 'node:fs';
if (!existsSync('dist/ui/preload.cjs')) {
  console.error('preload.cjs missing — tsconfig include does not cover src/ui/preload.cts');
  process.exit(1);
}
console.log('assets copied');
