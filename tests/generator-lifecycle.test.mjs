import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, copyFile, stat, writeFile, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, dirname, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
test('generator preserves unchanged inode and replaces changed files atomically in an isolated fixture', async () => {
  const directory = await mkdtemp(join(tmpdir(),'sdk-generator-'));
  const paths = ['schema/protocol-v1.schema.json','src/protocol.generated.ts','src/wire-limits.generated.ts','swift/Protocol.generated.swift'];
  try {
    for (const path of paths) { await mkdir(dirname(join(directory,path)),{ recursive:true }); await copyFile(path,join(directory,path)); }
    const generated = paths.slice(1);
    const before = await Promise.all(generated.map(path => stat(join(directory,path),{ bigint:true })));
    const run = () => {
      const result = spawnSync(process.execPath,[resolve('scripts/generate.mjs')],{ cwd:directory, encoding:'utf8' });
      assert.equal(result.status,0,result.stderr);
    };
    run();
    for (const [index,path] of generated.entries()) {
      const after = await stat(join(directory,path),{ bigint:true });
      assert.equal(after.ino,before[index].ino);
      assert.equal(after.mtimeNs,before[index].mtimeNs);
    }
    const path = join(directory,generated[0]);
    const expected = await readFile(path,'utf8');
    await writeFile(path,'stale');
    const previous = await stat(path,{ bigint:true });
    run();
    assert.equal(await readFile(path,'utf8'),expected);
    assert.notEqual((await stat(path,{ bigint:true })).ino,previous.ino);
  } finally { await rm(directory,{ recursive:true, force:true }); }
});
