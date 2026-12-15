import { mkdtemp, mkdir, readFile, writeFile, copyFile, cp, rm, access, readdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import assert from 'node:assert/strict';
const root = process.cwd();
const directory = await mkdtemp(join(tmpdir(),'integration-swift-consumer-'));
const report = { status: 'failed', module: 'IntegrationProtocol', steps: [] };
const swift = '/usr/bin/swift';
const environment = { PATH: '/usr/bin:/bin', HOME: join(directory,'home') };
const hash = data => createHash('sha256').update(data).digest('hex');
function run(name, command, args, cwd) {
  const result = spawnSync(command,args,{ cwd, env:environment,encoding:'utf8',timeout:120000,maxBuffer:10485760 });
  report.steps.push({ name, exitCode:result.status, signal:result.signal });
  if (result.status !== 0) throw new Error(`${name} failed: ${result.stderr || result.stdout || result.error?.message}`);
  return result.stdout;
}
try {
  await mkdir(environment.HOME);
  report.generatedSwiftSHA256 = hash(await readFile('swift/Protocol.generated.swift'));
  report.manifestSHA256 = hash(await readFile('Package.swift'));
  report.fixturesSHA256 = hash(await readFile('fixtures/contract.json'));
  run('sdk-swift-build',swift,['build','--scratch-path',resolve('.build/swiftpm')],root);
  const isolatedSDK = join(directory,'sdk');
  await mkdir(isolatedSDK);
  await copyFile('Package.swift',join(isolatedSDK,'Package.swift'));
  await cp('swift',join(isolatedSDK,'swift'),{ recursive:true });
  report.isolatedSDKFiles = (await readdir(isolatedSDK)).sort();
  assert.deepEqual(report.isolatedSDKFiles,['Package.swift','swift']);
  await assert.rejects(access(join(isolatedSDK,'node_modules')));
  report.isolatedSDKHasNodeModules = false;
  const consumer = join(directory,'consumer');
  await cp('tests/swift-consumer',consumer,{ recursive:true });
  const scratch = join(directory,'consumer-scratch');
  run('isolated-swift-consumer-build',swift,['build','--package-path',consumer,'--scratch-path',scratch],directory);
  const bin = run('isolated-swift-bin-path',swift,['build','--package-path',consumer,'--scratch-path',scratch,'--show-bin-path'],directory).trim();
  const actual = JSON.parse(run('isolated-swift-consumer-run',join(bin,'Consumer'),[join(root,'fixtures/contract.json'),join(root,'fixtures/providers.json'),join(root,'fixtures/provider-declaration-semantics.json')],directory));
  const fixtures = JSON.parse(await readFile('fixtures/contract.json','utf8'));
  const providerFixtures = JSON.parse(await readFile('fixtures/providers.json','utf8'));
  const semanticFixtures = JSON.parse(await readFile('fixtures/provider-declaration-semantics.json','utf8'));
  report.semanticFixturesSHA256 = hash(await readFile('fixtures/provider-declaration-semantics.json'));
  report.providerFixturesSHA256 = hash(await readFile('fixtures/providers.json'));
  assert.deepEqual(actual,[...fixtures.map(fixture=>({ name:fixture.name,expected:fixture.valid,accepted:fixture.valid })),...providerFixtures.map(fixture=>({name:`provider: ${fixture.name}`,expected:fixture.valid,accepted:fixture.valid})),...semanticFixtures.map(fixture=>({name:`semantic: ${fixture.name}`,expected:fixture.valid,accepted:fixture.valid}))]);
  report.fixtures = actual;
  report.fixtureCount = actual.length;
  report.status = 'passed';
} finally {
  await writeFile('.build/swift-consumer-report.json',JSON.stringify(report,null,2)+'\n');
  await rm(directory,{ recursive:true,force:true });
}
console.log(`Swift package consumer: ${report.fixtureCount} shared fixtures passed; .build/swift-consumer-report.json`);
