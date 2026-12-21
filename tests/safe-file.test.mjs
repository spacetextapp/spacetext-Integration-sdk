import test from 'node:test';
import assert from 'node:assert/strict';
import fs, { mkdtemp, realpath, mkdir, writeFile, rm } from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';
import { spawnSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { safeFile } from '../cli/source.mjs';
for (const path of ['package.json','src/helper.ts','icon.png']) test(`safeFile quickly rejects FIFO at ${path}`, async () => {
  const root = await realpath(await mkdtemp(join(tmpdir(),'sdk-safe-file-')));
  try {
    await mkdir(dirname(join(root,path)),{ recursive:true });
    assert.equal(spawnSync('mkfifo',[join(root,path)]).status,0);
    const script = `import {safeFile} from ${JSON.stringify(pathToFileURL(resolve('cli/source.mjs')).href)}; try { await safeFile(process.argv[1],process.argv[2]); process.exitCode=2; } catch(error) { if (!/regular file/.test(error.message)) { console.error(error.message); process.exitCode=3; } }`;
    const result = spawnSync(process.execPath,['--input-type=module','-e',script,root,path],{ timeout:1500,encoding:'utf8' });
    assert.equal(result.status,0,`${result.error?.code ?? result.stderr}: FIFO must fail without waiting for a writer`);
  } finally { await rm(root,{ recursive:true,force:true }); }
});
test('safeFile caps actual reading when a small file grows after fstat', async () => {
  const root = await realpath(await mkdtemp(join(tmpdir(),'sdk-safe-growth-')));
  const path = join(root,'package.json');
  await writeFile(path,'x');
  const originalOpen = fs.open;
  let bytesRead = 0;
  fs.open = async (...args) => {
    const handle = await originalOpen(...args);
    const originalStat = handle.stat.bind(handle), originalRead = handle.read.bind(handle);
    handle.stat = async () => { const snapshot = await originalStat(); await writeFile(path,'0123456789abcdef'); return snapshot; };
    handle.read = async (...args) => { const result = await originalRead(...args); bytesRead += result.bytesRead; return result; };
    return handle;
  };
  syncBuiltinESMExports();
  try { await assert.rejects(safeFile(root,'package.json',4),/bounded regular file/); assert.equal(bytesRead,5); }
  finally { fs.open=originalOpen; syncBuiltinESMExports(); await rm(root,{ recursive:true,force:true }); }
});
