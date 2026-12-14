import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
test('failed runtime CLI receives only the explicit environment', async () => {
  const directory = await mkdtemp(join(tmpdir(),'integration-runtime-env-'));
  try {
    await mkdir(join(directory,'dist'));
    await writeFile(join(directory,'dist/reference.iife.js'),'void 0;');
    const engine = join(directory,'failure-cli');
    await writeFile(engine,'#!/bin/sh\nif [ "${SDK_TEST_ENV_MARKER+x}" = x ] || [ "${HOME+x}" = x ]; then exit 9; fi\nprintf \'{"synthetic_marker":"absent","home":"absent"}\\n\'\nexit 3\n',{ mode: 0o700 });
    const result = spawnSync(process.execPath,[resolve('scripts/test-runtime.mjs')],{ cwd: directory, encoding:'utf8', env: { ...process.env, ENGINE:engine, SDK_TEST_ENV_MARKER:'non-secret-test-marker' } });
    assert.notEqual(result.status,0);
    const report = JSON.parse(await readFile(join(directory,'.build/runtime-report.json'),'utf8'));
    assert.equal(report.exitCode,3);
    assert.deepEqual(JSON.parse(report.stdout),{ synthetic_marker:'absent',home:'absent' });
    assert.equal(report.status,'failed');
  } finally { await rm(directory,{ recursive:true, force:true }); }
});
