import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, copyFile, readFile, writeFile, symlink, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
for (const [name, replacement, expected] of [
  ['unsupported schema constraints', { type: 'string', pattern: '^required-pattern$' }, /Unsupported keyword in schema node: pattern/],
  ['enum combined with length constraints', { type: 'string', enum: ['short'], minLength: 10, maxLength: 20 }, /Unsupported keyword in schema node: minLength/],
]) test(`generator rejects ${name}`, async () => {
  const directory = await mkdtemp(join(tmpdir(), 'integration-generator-'));
  try {
    await mkdir(join(directory,'schema'));
    await symlink(resolve('node_modules'), join(directory,'node_modules'));
    await copyFile('scripts/generate.mjs',join(directory,'generate.mjs'));
    const schema = JSON.parse(await readFile('schema/protocol-v1.schema.json','utf8'));
    schema.$defs.Identity = replacement;
    await writeFile(join(directory,'schema/protocol-v1.schema.json'),JSON.stringify(schema));
    const result = spawnSync(process.execPath,['generate.mjs'],{cwd:directory,encoding:'utf8'});
    assert.equal(result.status,1);
    assert.match(result.stderr,expected);
  } finally { await rm(directory,{recursive:true,force:true}); }
});
