import assert from 'node:assert/strict';
import { mkdir, writeFile, readFile, rm, access } from 'node:fs/promises';
import { spawn } from 'node:child_process';
const lock = '.build/artifacts.lock';
const report = { status: 'failed' };
async function exists(path) { try { await access(path); return true; } catch { return false; } }
function start(operation, env = process.env) {
  const child = spawn(process.execPath,['scripts/artifact-command.mjs',operation],{ env, stdio: ['ignore','pipe','pipe'] });
  let output = '';
  child.stdout.on('data',chunk => { output += chunk; });
  child.stderr.on('data',chunk => { output += chunk; });
  const done = new Promise((resolve,reject) => { child.once('error',reject); child.once('close',(code,signal) => resolve({ code, signal, output })); });
  return { child, done };
}
await mkdir('.build',{ recursive: true });
assert.equal(await exists(lock),false,'Another artifact operation owns the lock');
try {
  await mkdir(lock);
  await writeFile(`${lock}/sentinel`,'preserve');
  try {
    const conflict = await start('build').done;
    assert.notEqual(conflict.code,0);
    assert.match(conflict.output,/busy/);
    assert.equal(await readFile(`${lock}/sentinel`,'utf8'),'preserve');
    report.conflictExit = conflict.code;
    report.otherLockPreserved = true;
  } finally { await rm(lock,{ recursive: true }); }
  const failure = await start('test-runtime',{ ...process.env, ENGINE: '/nonexistent-internal-runtime-probe' }).done;
  assert.notEqual(failure.code,0);
  assert.equal(await exists(lock),false);
  report.failureExit = failure.code;
  report.failureReleased = true;
  const interrupted = start('build');
  try {
    const deadline = Date.now()+10000;
    while (!await exists(`${lock}/owner.json`)) {
      assert.ok(Date.now()<deadline,'Lock owner did not appear');
      await new Promise(resolve => setTimeout(resolve,10));
    }
    const owner = JSON.parse(await readFile(`${lock}/owner.json`,'utf8'));
    assert.equal(owner.pid,interrupted.child.pid);
    interrupted.child.kill('SIGTERM');
    const result = await interrupted.done;
    assert.notEqual(result.code,0);
    assert.equal(await exists(lock),false);
    report.signalExit = result.code;
    report.signalReleased = true;
  } finally { if (interrupted.child.exitCode === null && interrupted.child.signalCode === null) interrupted.child.kill('SIGTERM'); }
  const watch = start('dev');
  try {
    const deadline = Date.now()+10000;
    while (!await exists(`${lock}/owner.json`)) {
      assert.ok(Date.now()<deadline,'Watch did not acquire lock');
      await new Promise(resolve=>setTimeout(resolve,10));
    }
    const owner = JSON.parse(await readFile(`${lock}/owner.json`,'utf8'));
    assert.equal(owner.operation,'dev');
    const conflict = await start('build').done;
    assert.notEqual(conflict.code,0);
    assert.match(conflict.output,/busy/);
    watch.child.kill('SIGTERM');
    const result = await watch.done;
    assert.notEqual(result.code,0);
    assert.equal(await exists(lock),false);
    report.devHeldLock = true;
    report.devReleasedOnSignal = true;
  } finally { if (watch.child.exitCode === null && watch.child.signalCode === null) watch.child.kill('SIGTERM'); }
  report.status = 'passed';
} finally { await writeFile('.build/artifact-lock-report.json',JSON.stringify(report,null,2)+'\n'); }
console.log('Artifact lock: conflict/failure/signal checks passed');
