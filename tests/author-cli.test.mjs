import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { appendFile, mkdtemp, readFile, readdir, rm, realpath, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
test('author CLI creates without installing or executing code', async () => {
  const project = await realpath(await mkdtemp(join(tmpdir(), 'integration-cli-red-')));
  try {
    const result = spawnSync(process.execPath, [resolve('cli/index.mjs'), 'create', join(project, 'example'), '--javascript'], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
  } finally { await rm(project, { recursive: true, force: true }); }
});

test('author build retries late Finder metadata only in its own mirror', async () => {
  const root = await realpath(await mkdtemp(join(tmpdir(), 'integration-cleanup-')));
  try {
    const project = join(root, 'project');
    const cli = resolve('cli/index.mjs');
    const created = spawnSync(process.execPath, [cli, 'create', project], { encoding: 'utf8' });
    assert.equal(created.status, 0, created.stderr);
    const sibling = await mkdtemp(join(root, 'space-integration-check-'));
    await writeFile(join(sibling, '.DS_Store'), 'keep');
    const hook = join(root, 'finder.mjs');
    // 仅在独立 CLI 子进程中，等真实清理枚举完子项后再写入元数据。
    await writeFile(hook, `
      import fs from 'node:fs';
      import { basename, dirname, join } from 'node:path';
      const remove = fs.rmdir;
      let injected = false;
      fs.rmdir = (path, ...args) => {
        const dir = String(path);
        if ((!injected || process.env.REPEAT) && dirname(dir) === process.env.TMPDIR
            && basename(dir).startsWith('space-integration-check-') && !fs.readdirSync(dir).length) {
          fs.writeFileSync(join(dir, '.DS_Store'), 'late');
          injected = true;
          console.error('injected metadata');
        }
        return remove(path, ...args);
      };
    `);
    const before = await readdir(root);
    const build = (repeat = '') => spawnSync(process.execPath, ['--import', hook, cli, 'build', project],
      { encoding: 'utf8', env: { ...process.env, TMPDIR: root, REPEAT: repeat }, timeout: 60000 });
    const valid = build();
    assert.match(valid.stderr, /injected metadata/);
    assert.equal(valid.status, 0, valid.stderr);
    assert.deepEqual(await readdir(root), before);
    const entry = join(project, 'src/index.ts');
    const original = await readFile(entry);
    await appendFile(entry, '\nconst invalid: string = 1;\n');
    const invalid = build();
    assert.equal(invalid.status, 1);
    assert.match(invalid.stderr, /injected metadata/);
    assert.match(invalid.stderr, /Strict type check failed:[\s\S]*TS2322/);
    assert.deepEqual(await readdir(root), before);
    await writeFile(entry, original);
    const persistent = build('yes');
    assert.equal(persistent.status, 1);
    assert.match(persistent.stderr, /ENOTEMPTY/);
    assert.equal(await readFile(join(sibling, '.DS_Store'), 'utf8'), 'keep');
  } finally { await rm(root, { recursive: true, force: true }); }
});
