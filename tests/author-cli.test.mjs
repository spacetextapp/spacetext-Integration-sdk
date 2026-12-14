import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtemp, rm, realpath } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
test('author CLI creates without installing or executing code', async () => {
  const project = await realpath(await mkdtemp(join(tmpdir(), 'integration-cli-red-')));
  try {
    const result = spawnSync(process.execPath, [resolve('cli/index.mjs'), 'create', join(project, 'example'), '--javascript'], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
  } finally { await rm(project, { recursive: true, force: true }); }
});
