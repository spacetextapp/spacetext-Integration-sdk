import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, realpath, readFile, writeFile, rm, lstat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { PNG } from 'pngjs';
const cli = resolve('cli/index.mjs');
function run(args) { return spawnSync(process.execPath,[cli,...args],{ encoding:'utf8', timeout:30000 }); }
async function fixture(action) {
  const directory = await realpath(await mkdtemp(join(tmpdir(),'sdk-author-security-')));
  const project = join(directory,'example');
  try {
    const created = run(['create',project]);
    assert.equal(created.status,0,created.stderr);
    await action(project);
  } finally { await rm(directory,{ recursive:true, force:true }); }
}
test('explicit new Function is rejected before check/build/pack', async () => fixture(async project => {
  const source = join(project,'src/index.ts');
  await writeFile(source,`new Function('return "node:fs"');\n${await readFile(source,'utf8')}`);
  for (const operation of ['check','build','pack']) {
    const result = run([operation,project]);
    assert.equal(result.status,1,`${operation} accepted explicit runtime code generation`);
    assert.match(result.stderr,/runtime code generation/);
  }
}));
test('small CRC-valid duplicate IHDR is rejected before decoder allocation', async () => fixture(async project => {
  const first = PNG.sync.write({ width:1,height:1,data:Buffer.alloc(4) });
  const second = PNG.sync.write({ width:1025,height:1,data:Buffer.alloc(4100) });
  const duplicate = Buffer.concat([first.subarray(0,33),second.subarray(8)]);
  assert.equal(duplicate.readUInt32BE(16),1);
  assert.equal(PNG.sync.read(duplicate).width,1025);
  const manifestPath = join(project,'package.json');
  const manifest = JSON.parse(await readFile(manifestPath));
  manifest.spaceIntegration.icon = 'icon.png';
  await writeFile(manifestPath,JSON.stringify(manifest));
  await writeFile(join(project,'icon.png'),duplicate);
  for (const operation of ['check','build','pack']) {
    const result = run([operation,project]);
    assert.equal(result.status,1,`${operation} accepted duplicate IHDR`);
    assert.match(result.stderr,/PNG/);
  }
}));

test('CLI rejects FIFO manifest quickly and releases its own project lock', async () => fixture(async project => {
  const manifest = join(project,'package.json');
  await rm(manifest);
  assert.equal(spawnSync('mkfifo',[manifest]).status,0);
  const result = spawnSync(process.execPath,[cli,'check',project],{ encoding:'utf8',timeout:1500 });
  assert.equal(result.status,1,`${result.error?.code ?? result.stderr}: manifest FIFO must not block`);
  assert.match(result.stderr,/bounded regular file/);
  await assert.rejects(lstat(join(project,'.space-integration.lock')),{ code:'ENOENT' });
}));
