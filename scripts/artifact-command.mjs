import { mkdir, writeFile, rm } from 'node:fs/promises';
import { spawn } from 'node:child_process';
const operation = process.argv[2];
if (!['dev','build','pack','consumer-check','release-check','test-runtime','install','swift-check','author-test'].includes(operation)) throw new Error('Unsupported artifact operation');
if (process.platform === 'win32') throw new Error('Artifact checks require Unix process groups');
await mkdir('.build',{ recursive: true });
const lock = '.build/artifacts.lock';
try { await mkdir(lock); } catch (error) {
  if (error.code === 'EEXIST') throw new Error('Artifact operation is busy; existing lock was preserved');
  throw error;
}
let active, interrupted, safeToRelease = true;
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
function groupSignal(group, name) {
  if (!Number.isSafeInteger(group) || group <= 1 || group === process.pid) throw new Error('Unsafe process group');
  try { process.kill(-group, name); return true; } catch (error) { if (error.code === 'ESRCH') return false; throw error; }
}
function signal(name) {
  interrupted = name;
  if (active?.group) {
    groupSignal(active.group, name);
    if (!active.escalation) {
      const group = active.group;
      active.escalation = setTimeout(() => groupSignal(group, 'SIGKILL'), 250);
    }
  }
}
const onInterrupt = () => signal('SIGINT');
const onTerminate = () => signal('SIGTERM');
process.on('SIGINT',onInterrupt);
process.on('SIGTERM',onTerminate);
async function stopGroup(group) {
  if (!group || !groupSignal(group,0)) return;
  groupSignal(group,'SIGTERM');
  let deadline = Date.now()+250;
  while (groupSignal(group,0) && Date.now()<deadline) await pause(10);
  if (groupSignal(group,0)) groupSignal(group,'SIGKILL');
  deadline = Date.now()+2000;
  while (groupSignal(group,0) && Date.now()<deadline) await pause(10);
  if (groupSignal(group,0)) {
    safeToRelease = false;
    throw new Error('Descendant process group is still present; artifact lock retained');
  }
}
async function run(command,args) {
  if (interrupted) throw new Error(`Interrupted: ${interrupted}`);
  const child = spawn(command,args,{ stdio: 'inherit', detached: true });
  const invocation = { child, group: child.pid, escalation: undefined };
  active = invocation;
  try {
    await new Promise((resolve,reject) => {
      child.once('error',reject);
      child.once('close',(code,signal) => { code === 0 ? resolve() : reject(new Error(`${command} failed (${signal ?? code})`)); });
    });
  } finally {
    try { await stopGroup(invocation.group); }
    catch (error) { safeToRelease = false; throw error; }
    finally {
      if (invocation.escalation) clearTimeout(invocation.escalation);
      active = undefined;
    }
  }
}
async function build() {
  await run(process.execPath,['scripts/generate.mjs']);
  await run(process.execPath,['node_modules/typescript/bin/tsc']);
  await run(process.execPath,['scripts/build-reference.mjs']);
}
try {
  await writeFile(`${lock}/owner.json`,JSON.stringify({ pid: process.pid, operation }));
  if (operation === 'dev') await run(process.execPath,['node_modules/typescript/bin/tsc','--watch']);
  else if (operation === 'swift-check') await run(process.execPath,['scripts/swift-check.mjs']);
  else if (operation === 'install') await run('npm',['ci','--ignore-scripts']);
  else {
    if (operation === 'release-check') await run('npm',['run','lint']);
    await build();
    if (operation === 'author-test') await run(process.execPath,['tests/author-consumer.mjs']);
    if (operation === 'pack') await run('npm',['pack','--ignore-scripts']);
    if (operation === 'consumer-check' || operation === 'release-check') await run(process.execPath,['scripts/consumer-check.mjs']);
    if (operation === 'release-check') {
      await run('npm',['test']);
      await run(process.execPath,['tests/author-consumer.mjs']);
      await run(process.execPath,['scripts/swift-check.mjs']);
    }
    if (operation === 'test-runtime') await run(process.execPath,['scripts/test-runtime.mjs']);
  }
  if (interrupted) throw new Error(`Interrupted: ${interrupted}`);
} finally {
  process.off('SIGINT',onInterrupt);
  process.off('SIGTERM',onTerminate);
  if (safeToRelease) await rm(lock,{ recursive: true });
}
