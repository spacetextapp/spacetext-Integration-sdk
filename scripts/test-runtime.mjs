import assert from 'node:assert/strict';
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { spawn } from 'node:child_process';
import { isAbsolute } from 'node:path';
const engine = process.env.ENGINE;
await mkdir('.build', { recursive: true });
if (!engine) {
  await writeFile('.build/runtime-report.json', JSON.stringify({ status: 'not-requested', reason: 'ENGINE was not supplied' }, null, 2) + '\n');
  console.log('Runtime probe: not-requested (ENGINE was not supplied)');
  process.exit(0);
}
assert.ok(isAbsolute(engine), 'ENGINE must be an explicit absolute CLI path');
const sha256 = data => createHash('sha256').update(data).digest('hex');
const bundle = await readFile('dist/reference.iife.js');
const report = { engineSHA256: sha256(await readFile(engine)), bundleSHA256: sha256(bundle), engine, argv: ['4194304','262144','100'], status: 'failed' };
try {
  const child = spawn(engine, report.argv, { stdio: ['pipe','pipe','pipe'], env: { PATH: '/usr/bin:/bin' } });
  let stdout = '', stderr = '';
  const timer = setTimeout(() => child.kill('SIGKILL'), 10000);
  child.stdout.setEncoding('utf8').on('data', data => { stdout += data; });
  child.stderr.setEncoding('utf8').on('data', data => { stderr += data; });
  child.stdin.on('error', () => {});
  child.stdin.end(Buffer.concat([bundle, Buffer.from('\nSDKReference.run()\n')]));
  const exitCode = await new Promise((resolve, reject) => {
    child.once('error', reject);
    child.once('close', resolve);
  }).finally(() => clearTimeout(timer));
  Object.assign(report, { pid: child.pid, exitCode, stdout, stderr });
  assert.equal(exitCode, 0);
  const result = JSON.parse(stdout);
  assert.equal(result.status, 'ok');
  assert.equal(result.recovery_ok, true);
  assert.equal(result.pid, child.pid);
  assert.equal(result.malloc_limit, 4194304);
  assert.ok(Number.isSafeInteger(result.malloc_size) && result.malloc_size >= 0);
  assert.equal(typeof result.value, 'string');
  const value = JSON.parse(result.value);
  assert.deepEqual(value, JSON.parse(await readFile('fixtures/runtime-expected.json','utf8')));
  Object.assign(report, { status: 'passed', result, value });
} finally {
  await writeFile('.build/runtime-report.json', JSON.stringify(report, null, 2) + '\n');
}
console.log('Runtime probe: passed; evidence: .build/runtime-report.json');
