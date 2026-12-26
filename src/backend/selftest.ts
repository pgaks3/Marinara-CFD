import assert from 'node:assert/strict';
import { shq, shjoin } from './shquote.ts';
import { MockBackend } from './mock.ts';
import { OpenFoam } from './openfoam.ts';
import { selectBackend } from './factory.ts';

assert.equal(shq('a b'), "'a b'");
assert.equal(shq("it's"), `'it'\\''s'`);
assert.equal(shq('$(rm -rf /)'), "'$(rm -rf /)'");
assert.equal(shq(''), "''");
assert.equal(shjoin(['echo', 'a b', "c'd"]), `'echo' 'a b' 'c'\\''d'`);

const be = new MockBackend();
await be.init('demo');
await be.writeFile('system/controlDict', 'x');
assert.equal(await be.readFile('system/controlDict'), 'x');

const events: string[] = [];
be.scripts.set('rhoCentralFoam', async emit => {
  emit('Time = 0.0001');
  emit('Courant Number mean: 0.01 max: 0.28');
  emit('Solving for p, Initial residual = 0.02');
  return 0;
});
const res = await new OpenFoam(be, e => events.push(e.kind)).solver('rhoCentralFoam').done;
assert.equal(res.ok, true);
assert.deepEqual(events, ['time', 'courant', 'residual']);

const cancelling = be.run(['sleep']);
await cancelling.cancel();
assert.equal((await cancelling.done).code, 137);

const sel = await selectBackend({
  preferred: 'mock',
  wsl: { distro: 'x', user: 'y', caseRoot: '/z', openfoamBashrc: '/b' },
  bluecfd: { installRoot: 'C:\\x', caseRoot: 'C:\\y' },
});
assert.equal(sel.backend.kind, 'mock');

console.log('backend selftest passed');
