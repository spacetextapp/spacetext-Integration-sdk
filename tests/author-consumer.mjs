import assert from 'node:assert/strict';
import { mkdtemp, realpath, writeFile, readFile, rm, readdir, symlink, mkdir, stat } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import vm from 'node:vm';
import { PNG } from 'pngjs';
const directory = await realpath(await mkdtemp(join(tmpdir(),'space-author-consumer-')));
const root = process.cwd();
const report = { status: 'failed', steps: [], checks: [], providerInvocations: [] };
function run(name, command, args, cwd = directory, expected = 0) {
  const result = spawnSync(command,args,{ cwd, encoding: 'utf8', timeout: 60000, maxBuffer: 1048576 });
  report.steps.push({ name, exitCode: result.status, signal: result.signal, expected: expected === 0 ? 'success' : 'rejected' });
  assert.ok(expected === 0 ? result.status === 0 : result.status !== null && result.status !== 0, `${name}: ${result.stdout}\n${result.stderr}`);
  return result;
}
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
try {
  const packed = JSON.parse(run('SDK tarball','npm',['pack','--ignore-scripts','--json','--pack-destination',directory],root).stdout)[0];
  const tarball = join(directory,packed.filename);
  report.tarballSHA256 = hash(await readFile(tarball));
  await mkdir(join(root,'.build/provider-evidence'),{recursive:true});
  report.tarballPath = join(root,'.build/provider-evidence',`${report.tarballSHA256}.tgz`);
  await writeFile(report.tarballPath,await readFile(tarball));
  await writeFile(join(directory,'package.json'),'{"private":true,"type":"module"}');
  run('production-only independent install','npm',['install','--omit=dev','--ignore-scripts','--no-audit','--no-fund',tarball]);
  const cli = join(directory,'node_modules/.bin/space-integration');
  async function command(name, args, project, expected = 0) { return run(name,cli,args,project,expected); }
  for (const language of ['typescript','javascript']) {
    const project = join(directory,language);
    await command(`create ${language}`,['create',project,`--${language}`],directory);
    assert.ok(!(await readdir(project)).includes('node_modules'));
    const manifestPath = join(project,'package.json');
    const manifest = JSON.parse(await readFile(manifestPath));
    manifest.scripts = { build: 'exit 98', prepack: 'exit 99', prepare: 'exit 97' };
    await writeFile(manifestPath,JSON.stringify(manifest));
    const path = join(project,'src',`index.${language === 'typescript' ? 'ts' : 'js'}`);
    const original = '/*! @license Example platform adapter license */\n' + await readFile(path,'utf8');
    await writeFile(path,original);
    for (const operation of ['check','build','pack']) await command(`${language} ${operation}`,[operation],project);
    const metadata = JSON.parse(await readFile(join(project,'dist/integration.json')));
    assert.deepEqual(metadata.capabilities,['publish']);
    assert.equal(metadata.packageVersion,manifest.version);
    assert.equal(metadata.hostAPIVersion,'1');
    assert.equal(metadata.entryPoint,'integration.js');
    assert.equal(metadata.packageFormatVersion,1);
    const script = await readFile(join(project,'dist/integration.js'));
    assert.deepEqual(metadata.files['integration.js'],{ size:script.length, sha256:hash(script) });
    assert.ok(!script.toString().includes('Ajv'));
    assert.ok(script.toString().includes('@license Example platform adapter license'));
    const context = vm.createContext({});
    vm.runInContext(script.toString(),context);
    assert.equal(context.SpaceIntegration.default.declaration.packageVersion,manifest.version);
    assert.deepEqual(Array.from(context.SpaceIntegration.default.capabilities),['publish']);
    const archive = join(project,`${metadata.id}-${manifest.version}.spaceintegration.zip`);
    const previous = await readFile(archive);
    run(`${language} standard ZIP exact bytes`,'python3',['-c',`import zipfile,json,hashlib,sys,stat
z=zipfile.ZipFile(sys.argv[1]); assert z.namelist()==['integration.json','integration.js']
m=json.loads(z.read('integration.json'))
for i in z.infolist():
 assert stat.S_ISREG(i.external_attr>>16); assert not i.flag_bits&1; assert i.extract_version<45
 if i.filename!='integration.json':
  b=z.read(i); assert m['files'][i.filename]=={'size':len(b),'sha256':hashlib.sha256(b).hexdigest()}
`,archive]);
    await command(`${language} deterministic ZIP`,['pack'],project);
    assert.equal(hash(await readFile(archive)),hash(previous));
    const module = original.slice(original.indexOf('    publish: {'),original.lastIndexOf('\n  },'));
    const syncModule = `    sync: {
      async prepare(request) { return { status: 'blocked', analysisID: request.payload.analysisID, analysisGeneration: request.payload.analysisGeneration, inputDigest: request.payload.inputDigest, code: 'unsupported', reason: 'Sync adapter is not configured' }; },
      async apply(request) { return createSyncChildReceipt(request, {}, { fact: 'not-written', reason: 'Sync adapter is not configured' }); },
      async verify() { return { childFacts: [], currentTarget: 'unknown' }; },
    },`;
    await writeFile(path,original.replace("import { defineIntegration }", "import { createSyncChildReceipt, defineIntegration }").replace(module,`${module}\n${syncModule}`));
    await command(`${language} actual multi-module`,['build'],project);
    assert.deepEqual(JSON.parse(await readFile(join(project,'dist/integration.json'))).capabilities,['publish','sync']);
    await writeFile(path,`if (Date.now() > 0) throw new Error('AUTHOR_EXECUTION_PROBE');\n${original}`);
    await command(`${language} does not execute malicious top level`,['build'],project);
    const maliciousBundle = await readFile(join(project,'dist/integration.js'),'utf8');
    assert.throws(() => vm.runInNewContext(maliciousBundle),/AUTHOR_EXECUTION_PROBE/);
    report.checks.push(`${language}: CLI passed with unconditional live top-level throw; explicit VM execution throws`);
    const cases = [
      ['wrong result type',original.replace("status: 'blocked'", "status: 42")],
      ['Node import',`import fs from 'node:fs';\n${original}`],
      ['DOM',`document.createElement('div');\n${original}`],
      ['Node global',`process.exit(0);\n${original}`],
      ['explicit Function constructor',`new Function('return "node:fs"');\n${original}`],
      ['dynamic import',`import('./other.js');\n${original}`],
      ['dynamic declaration',original.replace("id: 'example.integration'", "id: String('example.integration')")],
      ['missing stage',original.replace('async verify()', 'async missing()')],
      ['fake binding',original.replace("from '@spacetext/integration-sdk'", "from './fake.js'")],
      ['duplicate keys',original.replace("mappingVersion: '1'", "mappingVersion: '1', mappingVersion: '2'")],
      ['computed key',original.replace("id: 'example.integration'", "['id']: 'example.integration'")],
      ['spread metadata',original.replace("id: 'example.integration'", "...{ id: 'example.integration' }")],
      ['getter metadata',original.replace("id: 'example.integration'", "get id() { return 'example.integration'; }")],
      ['type suppression',`// @ts-nocheck\n${original}`],
      ['type reference escape',`/// <reference path="../../private-secret.d.ts" />\n${original}`],
      ['JSDoc type escape',`/** @type {import("../../private-secret.js").Secret} */\nlet privateValue;\n${original}`],
      ['JSDoc import escape',`/** @import { Secret } from '../../private-secret.js' */\n${original}`],
      ['relative escape',`import '../../private-secret.js';\n${original}`],
      ['unknown declaration key',original.replace("id: 'example.integration'", "id: 'example.integration', extra: true")],
      ['package path escape',original.replace("id: 'example.integration'", "id: '../escape'")],
    ];
    await writeFile(join(directory,'private-secret.js'),'throw new Error("PRIVATE_SECRET_MUST_NOT_BE_READ")');
    await writeFile(join(directory,'private-secret.d.ts'),'PRIVATE_SECRET_MUST_NOT_BE_READ');
    const preservedDist = hash(await readFile(join(project,'dist/integration.js')));
    for (const [name,text] of cases) {
      await writeFile(path,text);
      const result = await command(`${language} reject ${name}`,['pack'],project,1);
      assert.ok(!`${result.stdout}${result.stderr}`.includes('PRIVATE_SECRET_MUST_NOT_BE_READ'));
      assert.equal(hash(await readFile(archive)),hash(previous));
      assert.equal(hash(await readFile(join(project,'dist/integration.js'))),preservedDist);
    }
    await writeFile(path,original);
    await writeFile(join(project,'src/helper.js'), 'export const answer = 42;');
    await writeFile(path,`import { answer } from './helper.js';\nif (answer !== 42) throw new Error('bad helper');\n${original}`);
    await command(`${language} relative src closure`,['check'],project);
    await rm(join(project,'src/helper.js'));
    await writeFile(path,original);
    await symlink(join(directory,'private-secret.js'),join(project,'src/linked.js'));
    await command(`${language} reject source symlink`,['check'],project,1);
    await rm(join(project,'src/linked.js'));
    const modified = { ...manifest, spaceIntegration: { ...manifest.spaceIntegration, icon:'icon.png' } };
    await writeFile(manifestPath,JSON.stringify(modified));
    await writeFile(join(project,'icon.png'),'invalid icon');
    await command(`${language} reject bad icon`,['pack'],project,1);
    assert.equal(hash(await readFile(archive)),hash(previous));
    const validIcon = PNG.sync.write({ width: 1, height: 1, data: Buffer.from([255,0,0,255]) });
    await writeFile(join(project,'icon.png'),validIcon);
    await command(`${language} valid PNG package`,['pack'],project);
    run(`${language} icon ZIP whitelist`,'python3',['-c',"import zipfile,sys,json,hashlib; z=zipfile.ZipFile(sys.argv[1]); assert z.namelist()==['integration.json','integration.js','icon.png']; b=z.read('icon.png'); assert json.loads(z.read('integration.json'))['files']['icon.png']=={'size':len(b),'sha256':hashlib.sha256(b).hexdigest()}",archive]);
    const largeHeader = PNG.sync.write({ width:1025,height:1,data:Buffer.alloc(4100) });
    const duplicateHeader = Buffer.concat([validIcon.subarray(0,33),largeHeader.subarray(8)]);
    assert.equal(PNG.sync.read(duplicateHeader).width,1025);
    await writeFile(join(project,'icon.png'),duplicateHeader);
    await command(`${language} reject CRC-valid duplicate icon IHDR`,['pack'],project,1);
    const corrupt = Buffer.from(validIcon); corrupt[29] ^= 1;
    await writeFile(join(project,'icon.png'),corrupt);
    await command(`${language} reject icon CRC`,['pack'],project,1);
    const oversizedDimensions = Buffer.from(validIcon); oversizedDimensions.writeUInt32BE(1025,16);
    await writeFile(join(project,'icon.png'),oversizedDimensions);
    await command(`${language} reject icon dimensions`,['pack'],project,1);
    await writeFile(join(project,'icon.png'),Buffer.alloc(262145));
    await command(`${language} reject icon byte limit`,['pack'],project,1);
    await rm(join(project,'icon.png'));
    await symlink(join(directory,'private-secret.js'),join(project,'icon.png'));
    await command(`${language} reject icon symlink`,['pack'],project,1);
    await rm(join(project,'icon.png'));
    await writeFile(manifestPath,JSON.stringify(manifest).replace('"version":','"version":"0.2.0","version":'));
    await command(`${language} reject duplicate JSON`,['check'],project,1);
    await writeFile(manifestPath,JSON.stringify(manifest));
    await mkdir(join(project,'.space-integration.lock'));
    await command(`${language} preserve existing project lock`,['build'],project,1);
    assert.ok((await stat(join(project,'.space-integration.lock'))).isDirectory());
    await rm(join(project,'.space-integration.lock'),{ recursive:true });
    await rm(join(project,'dist'),{ recursive:true });
    await symlink(directory,join(project,'dist'));
    await command(`${language} reject output symlink`,['build'],project,1);
    await rm(join(project,'dist'));
  }
  for (const language of ['typescript','javascript']) {
    const project = join(directory,`providers-${language}`);
    run(`provider create ${language}`,cli,['create',project,`--${language}`]);
    const path = join(project,'src',`index.${language === 'typescript' ? 'ts' : 'js'}`);
    const original = await readFile(path,'utf8');
    const declarationSource = original.replace("authentication: 'none'", "authentication: 'host-account', account:{methods:[{id:'token',kind:'bearer-token',label:'Token'}]}").replace("networkOrigins: [],", "networkOrigins: [], configuration: {fields:[{id:'folder',role:'location',kind:'location',label:'Folder',required:true}]},");
    assert.notEqual(declarationSource,original,'Template origin insertion anchor');
    const providerSource = declarationSource.replace('  modules: {', `  providers: {
    account: {async resolve() {return {status:'connected',subjectID:'subject',displayName:'Account'};}},
    configuration: {async validate() {return {errors:[]};}},
    locations: {async query() {return {items:[{id:'root',name:'Root',expandable:false,selectable:true}]};}},
    remote: {async read(request, services) {await services.checkCancelled(); return {status:'unavailable',reason:'not-found'};}},
  },
  modules: {`);
    await writeFile(path,providerSource);
    for (const operation of ['check','build','pack']) run(`provider ${language} ${operation}`,cli,[operation],project);
    const metadata = JSON.parse(await readFile(join(project,'dist/integration.json')));
    assert.deepEqual(metadata.capabilities,['publish']);
    assert.deepEqual(metadata.providers,['account.resolve','configuration.validate','locations.query','remote.read']);
    assert.equal(metadata.configuration.fields[0].kind,'location');
    const context = vm.createContext({});
    vm.runInContext(await readFile(join(project,'dist/integration.js'),'utf8'),context);
    const query={protocolVersion:'1',hostAPIVersion:'1',requestID:'query',generation:1,installationID:'installation',installationGeneration:1,integrationID:metadata.id,packageVersion:metadata.packageVersion,deadlineEpochMilliseconds:100,cancellationID:'cancel',capabilityReferences:[],provider:'remote.read',payload:{accountID:'account',targetID:'remote',values:[]}};
    let cancellationCalls=0;
    const result=await context.SpaceIntegration.default.providers.remote.read(query,{async request(frame){assert.equal(frame.service,'checkCancelled');cancellationCalls++;return {status:'ok',service:frame.service};}});
    assert.equal(result.reason,'not-found');assert.equal(cancellationCalls,1);
    assert.equal((await context.SpaceIntegration.default.providers.account.resolve({...query,provider:'account.resolve',payload:{accountID:'account',methodID:'token'}},{})).subjectID,'subject');
    assert.equal((await context.SpaceIntegration.default.providers.configuration.validate({...query,provider:'configuration.validate',payload:{accountID:'account',values:[]}},{})).errors.length,0);
    assert.equal((await context.SpaceIntegration.default.providers.locations.query({...query,provider:'locations.query',payload:{accountID:'account',fieldID:'folder',values:[]}},{})).items[0].id,'root');
    report.providerInvocations.push({language,methods:['account.resolve','configuration.validate','locations.query','remote.read']});
    for(const [name,source] of [
      ['missing method',providerSource.replace('async read(request, services)','async wrong(request, services)')],
      ['unknown provider',providerSource.replace('remote: {','router: {')],
      ['getter',providerSource.replace('remote: {','get remote() { return {')],
      ['secret declaration',providerSource.replace("kind:'bearer-token',label:'Token'", "kind:'bearer-token',label:'Token',token:'secret'")],
      ['bad field dependency',providerSource.replace("id:'folder',", "id:'folder',dependsOn:['unknown'],")],
    ]) {await writeFile(path,source);const rejected=run(`provider ${language} rejects ${name}`,cli,['check'],project,1);if(name==='secret declaration'){assert.equal((source.match(/account:\s*{\s*methods:/g) ?? []).length,1);assert.match(rejected.stderr,/Invalid provider declarations/);assert.doesNotMatch(rejected.stderr,/Duplicate/);}}
    report.checks.push(`${language}: optional providers from actual methods, static CLI and neutral bundle service invocation`);
  }
  report.status = 'passed';
} finally {
  await writeFile(join(root,'.build/author-consumer-report.json'),JSON.stringify(report,null,2)+'\n');
  await rm(directory,{ recursive: true, force: true });
}
console.log('Independent production tarball author TS/JS positive and negative checks: passed');
