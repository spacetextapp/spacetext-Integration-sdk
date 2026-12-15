import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, copyFile, readFile, rm, access } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawn } from 'node:child_process';
const wait = ms => new Promise(resolve => setTimeout(resolve,ms));
async function exists(path) { try { await access(path); return true; } catch { return false; } }
const report = { status: 'failed', signals: [] };
try {
  for (const signal of ['SIGTERM','SIGINT']) {
    const directory = await mkdtemp(join(tmpdir(),'integration-artifact-group-'));
    let owner, writer;
    try {
      await mkdir(join(directory,'scripts'));
      await mkdir(join(directory,'node_modules/typescript/bin'),{ recursive:true });
      await copyFile('scripts/artifact-command.mjs',join(directory,'scripts/artifact-command.mjs'));
      await writeFile(join(directory,'scripts/consumer-check.mjs'),'export async function consumerCheck() {}');
      for (const path of ['scripts/generate.mjs','scripts/build-reference.mjs','node_modules/typescript/bin/tsc']) await writeFile(join(directory,path),'void 0;');
      await writeFile(join(directory,'package.json'),JSON.stringify({ type:'module',scripts:{ lint:'node -e "void 0"',test:'sh ./writer-shell.sh' } }));
      await writeFile(join(directory,'writer-shell.sh'),`"${process.execPath}" writer.mjs &\nwait\n`);
      await writeFile(join(directory,'writer.mjs'),"import{writeFileSync,appendFileSync}from'node:fs';writeFileSync('writer.pid',String(process.pid));process.on('SIGTERM',()=>{});process.on('SIGINT',()=>{});setInterval(()=>appendFileSync('writes.log','x'),10);");
      owner = spawn(process.execPath,['scripts/artifact-command.mjs','release-check'],{ cwd:directory,stdio:['ignore','ignore','ignore'] });
      const done = new Promise((resolve,reject) => { owner.once('error',reject);owner.once('close',(code,signal)=>resolve({code,signal})); });
      const deadline = Date.now()+10000;
      while (!await exists(join(directory,'writer.pid')) || !await exists(join(directory,'writes.log'))) {
        assert.ok(Date.now()<deadline,'npm shell writer did not start'); await wait(10);
      }
      writer = Number(await readFile(join(directory,'writer.pid'),'utf8'));
      owner.kill(signal);
      let timeout;
      const result = await Promise.race([done,new Promise((_,reject)=>{ timeout=setTimeout(()=>reject(new Error('Owner did not terminate')),10000); })]).finally(()=>clearTimeout(timeout));
      assert.notEqual(result.code,0);
      assert.equal(await exists(join(directory,'.build/artifacts.lock')),false);
      const before = await readFile(join(directory,'writes.log'),'utf8');
      await wait(150);
      assert.equal(await readFile(join(directory,'writes.log'),'utf8'),before,'Descendant kept writing after lock release');
      assert.throws(()=>process.kill(writer,0),{code:'ESRCH'});
      writer = undefined;
      report.signals.push({ signal, exitCode:result.code, descendantStopped:true, writesAfterRelease:0 });
    } finally {
      if (writer) { try { process.kill(writer,'SIGKILL'); } catch {} }
      if (owner && owner.exitCode === null && owner.signalCode === null) owner.kill('SIGTERM');
      await rm(directory,{recursive:true,force:true});
    }
  }
  report.status = 'passed';
} finally { await writeFile('.build/artifact-process-group-report.json',JSON.stringify(report,null,2)+'\n'); }
console.log('Artifact npm/shell descendant signal checks passed');
