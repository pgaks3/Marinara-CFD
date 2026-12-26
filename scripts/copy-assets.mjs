#!/usr/bin/env node
/** tsc emits only .js; screens, scripts and the three runtime are copied beside it. */
import { copyFileSync, cpSync, existsSync, mkdirSync } from 'node:fs';
import path from 'node:path';

const pairs = [
  ['src/ui/screens', 'dist/ui/screens', ['.html']],
  ['src/case', 'dist/case', ['.py']],
  ['src/provision', 'dist/provision', ['.sh']],
];

for (const [from, to, exts] of pairs) {
  mkdirSync(to, { recursive: true });
  const { readdirSync } = await import('node:fs');
  for (const name of readdirSync(from)) {
    if (!exts.some((e) => name.endsWith(e))) continue;
    copyFileSync(path.join(from, name), path.join(to, name));
  }
}

// three is vendored so packaging never has to reason about node_modules ignores.
cpSync('node_modules/three/build', 'dist/vendor/three/build', { recursive: true });
cpSync('node_modules/three/examples/jsm', 'dist/vendor/three/examples/jsm', { recursive: true });

console.log('assets copied');

for (const must of ['dist/ui/preload.cjs', 'dist/vendor/three/build/three.module.js', 'dist/vendor/three/examples/jsm/loaders/STLLoader.js']) {
  if (!existsSync(must)) {
    console.error(`${must} missing`);
    process.exit(1);
  }
}