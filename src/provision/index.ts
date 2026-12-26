import { spawn } from 'node:child_process';
import { appendLog } from './log.js';
import { DISTRO } from './wsl.js';
import type { Step } from './wsl.js';

export class ProvisionError extends Error {
  constructor(message: string, readonly stage: string) { super(message); }
}

/** Feeds the script on stdin; nothing is staged inside the distro. */
export async function provision(on: (s: Step) => void, script: string): Promise<void> {
  on({ stage: 'provision', message: 'Installing OpenFOAM', percent: 70 });
  await appendLog('provision', 'provisioning started');

  await new Promise<void>((resolve, reject) => {
    const p = spawn('wsl.exe', ['-d', DISTRO, '-u', 'root', '--', 'bash', '-s'], { windowsHide: true });
    p.stdin.end(script);
    p.stdout.on('data', d => {
      for (const line of String(d).split('\n').filter(Boolean)) {
        void appendLog('provision', line);
        on({ stage: 'provision', message: line.slice(0, 120), percent: 70 });
      }
    });
    p.stderr.on('data', d => {
      for (const line of String(d).split('\n').filter(Boolean)) void appendLog('provision', line);
    });
    p.on('error', e => reject(new ProvisionError(e.message, 'provision')));
    p.on('close', code => (code === 0 ? resolve() : reject(new ProvisionError(`provisioning exited ${code}`, 'provision'))));
  });
}

/** A real shot through checkMesh proves the stack, not just that binaries exist. */
export async function verify(on: (s: Step) => void): Promise<void> {
  on({ stage: 'verify', message: 'Running a test shot', percent: 92 });
  // blockMesh needs a dictionary; a stock 10 mm cube proves the toolchain end to end.
  const dict = [
    'FoamFile { version 2.0; format ascii; class dictionary; object blockMeshDict; }',
    'vertices ( (-0.01 -0.01 -0.01) (0.01 -0.01 -0.01) (0.01 0.01 -0.01) (-0.01 0.01 -0.01)',
    '           (-0.01 -0.01 0.01) (0.01 -0.01 0.01) (0.01 0.01 0.01) (-0.01 0.01 0.01) );',
    'blocks ( hex (0 1 2 3 4 5 6 7) (10 10 10) simpleGrading (1 1 1) );',
    'boundary ( walls { type wall; faces ( (0 3 2 1) (4 5 6 7) (0 1 5 4) (2 3 7 6) (1 2 6 5) (0 4 7 3) ); } );',
  ].join('\n');

  const control = [
    'FoamFile { version 2.0; format ascii; class dictionary; object controlDict; }',
    'application icoFoam;',
    'startFrom startTime;',
    'startTime 0;',
    'endTime 1;',
    'deltaT 0.001;',
    'writeControl timeStep;',
    'writeInterval 1;',
  ].join('\n');

  const schemes = [
    'FoamFile { version 2.0; format ascii; class dictionary; object fvSchemes; }',
    'ddtSchemes { default steadyState; }',
    'gradSchemes { default Gauss linear; }',
    'divSchemes { default none; }',
    'laplacianSchemes { default Gauss linear corrected; }',
    'interpolationSchemes { default linear; }',
    'snGradSchemes { default corrected; }',
  ].join('\n');

  const solution = [
    'FoamFile { version 2.0; format ascii; class dictionary; object fvSolution; }',
    'solvers { }',
  ].join('\n');

  const script = [
    'source /usr/lib/openfoam/openfoam2406/etc/bashrc',
    'cd /home/cfd',
    'rm -rf verify && mkdir -p verify/constant/polyMesh verify/system && cd verify',
    `cat > constant/polyMesh/blockMeshDict <<'EOF'`,
    dict,
    'EOF',
    `cat > system/controlDict <<'EOF'`,
    control,
    'EOF',
    `cat > system/fvSchemes <<'EOF'`,
    schemes,
    'EOF',
    `cat > system/fvSolution <<'EOF'`,
    solution,
    'EOF',
    'blockMesh > log.blockMesh 2>&1 || { tail -25 log.blockMesh; exit 3; }',
    'checkMesh > log.checkMesh 2>&1 || { tail -25 log.checkMesh; exit 4; }',
    'echo ok',
  ].join('\n');

  await new Promise<void>((resolve, reject) => {
    const p = spawn('wsl.exe', ['-d', DISTRO, '-u', 'cfd', '--', 'bash', '-s'], { windowsHide: true });
    let out = '';
    p.stdout.on('data', d => { out += d; });
    p.stderr.on('data', d => { out += d; });
    p.stdin.end(script);
    p.on('error', e => reject(new ProvisionError(e.message, 'verify')));
    p.on('close', code => {
      if (code === 0) return resolve();
      const tail = out.trim().split('\n').slice(-8).join(' | ');
      reject(new ProvisionError(`test shot failed (${code}): ${tail}`, 'verify'));
    });
  });
}
