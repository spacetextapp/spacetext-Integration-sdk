import { mkdtemp, readFile, writeFile, copyFile, rm } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
export async function consumerCheck() {
  const root = process.cwd();
  const directory = await mkdtemp(join(tmpdir(), 'integration-consumer-'));
  const manifest = JSON.parse(await readFile('package.json','utf8'));
  const report = { status: 'failed', packageName: manifest.name, packageVersion: manifest.version, steps: [] };
  function run(name, command, args, cwd) {
    const result = spawnSync(command, args, { cwd, encoding: 'utf8', timeout: 60000, maxBuffer: 10485760 });
    report.steps.push({ name, exitCode: result.status, signal: result.signal, ...(result.error ? { error: result.error.message } : {}) });
    if (result.status !== 0) throw new Error(`${name} failed: ${result.stderr || result.error?.message}`);
    return result.stdout;
  }
  try {
    const packed = JSON.parse(run('pack', 'npm', ['pack','--ignore-scripts','--json','--pack-destination',directory], root))[0];
    const archive = join(directory,packed.filename);
    report.tarballSHA256 = createHash('sha256').update(await readFile(archive)).digest('hex');
    report.tarball = packed.filename;
    await writeFile(join(directory,'package.json'),JSON.stringify({ private: true, type: 'module' }));
    run('install', 'npm', ['install','--ignore-scripts','--no-audit','--no-fund',archive], directory);
    const installed = JSON.parse(await readFile(join(directory,'node_modules',manifest.name,'package.json'),'utf8'));
    assert.equal(installed.version,manifest.version);
    const fixtures = JSON.parse(await readFile('fixtures/contract.json','utf8'));
    await writeFile(join(directory,'input.json'),fixtures[0].json);
    await copyFile('fixtures/contract.json',join(directory,'contract.json'));
    for (const file of ['consumer.mts','runtime.mjs']) await copyFile(`tests/consumer/${file}`,join(directory,file));
    run('typescript-compile', process.execPath, [resolve('node_modules/typescript/bin/tsc'),'--strict','--target','ES2022','--module','NodeNext','consumer.mts'], directory);
    run('typescript-runtime', process.execPath, ['consumer.mjs'], directory);
    run('javascript-wire-inputs', process.execPath, ['runtime.mjs'], directory);
    report.status = 'passed';
  } finally {
    await writeFile('.build/consumer-report.json',JSON.stringify(report,null,2)+'\n');
    await rm(directory,{ recursive: true, force: true });
  }
  console.log('Independent tarball consumer: passed; .build/consumer-report.json');
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await consumerCheck();
