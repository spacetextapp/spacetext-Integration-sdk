import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import * as protocol from '../dist/protocol-node.js';
import { defineIntegration } from '../dist/index.js';
const declaration = { id:'example.query',packageVersion:'1',mappingVersion:'1',hostAPIVersion:'1',contentTypes:['text/plain'],authentication:'none',networkOrigins:['https://example.test'] };
const modules = { publish:{ async prepare(){ return {status:'no-change',reason:'same'}; },async apply(){},async verify(){} } };
test('providers have independent bounded wire entry points', () => {
  assert.equal(typeof protocol.parseProviderRequest,'function');
  assert.equal(typeof protocol.parseProviderResponse,'function');
});
test('provider capability comes from captured own data methods without changing operations', async () => {
  let calls = 0;
  const remote = { async read(request,services) { calls++; await services.checkCancelled(); return {status:'unavailable',reason:'not-found'}; } };
  const integration = defineIntegration({ declaration, modules, providers:{remote} });
  assert.deepEqual(integration.providerCapabilities,['remote.read']);
  assert.deepEqual(integration.capabilities,['publish']);
  assert.ok(Object.isFrozen(integration.providers.remote));
  remote.read = () => { throw new Error('replaced'); };
  const request = {protocolVersion:'1',hostAPIVersion:'1',requestID:'q',generation:1,installationID:'install',installationGeneration:1,integrationID:'example.query',packageVersion:'1',deadlineEpochMilliseconds:100,cancellationID:'cancel',capabilityReferences:[],provider:'remote.read',payload:{targetID:'target',values:[]}};
  const result = await integration.providers.remote.read(request,{async request(frame){assert.equal(frame.service,'checkCancelled');return {service:frame.service,status:'ok'};}});
  assert.equal(result.reason,'not-found');
  assert.equal(calls,1);
  assert.equal('providers' in defineIntegration({declaration,modules}),false);
});
test('provider methods reject getters, inheritance, unknown methods and anonymous account', () => {
  let reads = 0;
  const bad = [{get read(){reads++;return ()=>{};}},Object.create({read(){}}),{read(){},extra(){}}];
  for(const remote of bad) assert.throws(()=>defineIntegration({declaration,modules,providers:{remote}}));
  assert.equal(reads,0);
  assert.throws(()=>defineIntegration({declaration,modules,providers:{account:{resolve(){}}}}));
  assert.throws(()=>defineIntegration({declaration,modules,providers:{ui:{render(){}}}}));
});
test('standard declarations reject incompatible defaults, cycles and secrets', () => {
  const fields = [{id:'title',role:'title',label:'Title',kind:'text',required:true,default:'Document'}];
  assert.doesNotThrow(()=>defineIntegration({declaration:{...declaration,configuration:{fields}},modules}));
  for(const invalid of [
    [...fields,...fields],
    [{...fields[0],default:true}],
    [{...fields[0],dependsOn:['missing']}],
    [{...fields[0],dependsOn:['title']}],
    [{...fields[0],clientSecret:'secret'}],
    [{...fields[0],kind:'secret'}],
  ]) assert.throws(()=>defineIntegration({declaration:{...declaration,configuration:{fields:invalid}},modules}));
  assert.throws(()=>defineIntegration({declaration:{...declaration,account:{methods:[{id:'token',kind:'bearer-token',label:'Token'}]}},modules}));
});
const oauth = {id:'oauth',kind:'oauth2',label:'Sign in',authorizationEndpoint:'https://example.test/auth',tokenEndpoint:'https://example.test/token',scopes:['documents'],tokenRequestEncoding:'json',clientAuthentication:'body',pkce:'S256',clientConfiguration:'user-application'};
test('OAuth declaration is finite and secrets stay host-owned', () => {
  const authenticated = {...declaration,authentication:'host-account',account:{methods:[oauth]}};
  assert.doesNotThrow(()=>defineIntegration({declaration:authenticated,modules,providers:{account:{async resolve(){return {status:'connected',subjectID:'subject',displayName:'Example'};}}}}));
  for(const change of [{clientSecret:'secret'},{redirectURI:'app://callback'},{pkce:'plain'},{tokenEndpoint:'http://example.test/token'},{authorizationEndpoint:'https://elsewhere.test/auth'},{tokenEndpoint:'https://user:password@example.test/token'},{resolver:'data.token'}]) assert.throws(()=>defineIntegration({declaration:{...authenticated,account:{methods:[{...oauth,...change}]}},modules}));
});
test('shared provider fixtures and strict cross-entry rejection', async () => {
  const cases=JSON.parse(await readFile('fixtures/providers.json','utf8'));
  for(const fixture of cases){
    const parse=fixture.kind==='request'?protocol.parseProviderRequest:protocol.parseProviderResponse;
    if(fixture.valid) assert.doesNotThrow(()=>parse(fixture.json),fixture.name); else assert.throws(()=>parse(fixture.json),fixture.name);
    assert.throws(()=>protocol.parseEnvelope(fixture.json));
    assert.throws(()=>protocol.parseHostServiceRequest(fixture.json));
    assert.throws(()=>protocol.parseHostServiceResponse(fixture.json));
  }
});

test('query invocation rejects mismatched scope, values and returned fields before service use', async () => {
  let calls=0;
  const fields=[{id:'folder',role:'location',label:'Folder',kind:'location',required:true},{id:'format',role:'extension',label:'Format',kind:'choice',required:true,options:[{value:'text',label:'Text'}]}];
  const input={...declaration,configuration:{fields}};
  const integration=defineIntegration({declaration:input,modules,providers:{configuration:{async validate(){return {errors:[{fieldID:'unknown',code:'invalid',message:'Invalid'}]};}},locations:{async query(){calls++;return {items:[]};}},remote:{async read(){calls++;return {status:'unavailable',reason:'not-found'};}}}});
  fields[0].id='mutated';
  assert.equal(integration.declaration.configuration.fields[0].id,'folder');
  assert.ok(Object.isFrozen(integration.declaration.configuration.fields));
  const base={protocolVersion:'1',hostAPIVersion:'1',requestID:'q',generation:1,installationID:'install',installationGeneration:1,integrationID:'example.query',packageVersion:'1',deadlineEpochMilliseconds:100,cancellationID:'cancel',capabilityReferences:[],provider:'locations.query',payload:{fieldID:'folder',values:[]}};
  const bridge={async request(){throw new Error('Unexpected service');}};
  await integration.providers.locations.query(base,bridge);
  assert.equal(calls,1);
  for(const changed of [{integrationID:'another'},{packageVersion:'2'},{provider:'remote.read'},{payload:{fieldID:'mutated',values:[]}},{payload:{fieldID:'folder',accountID:'anonymous',values:[]}},{payload:{fieldID:'folder',values:[{fieldID:'format',value:'invalid'}]}},{payload:{fieldID:'folder',values:[{fieldID:'format',value:'text'},{fieldID:'format',value:'text'}]}}]) await assert.rejects(integration.providers.locations.query({...base,...changed},bridge));
  assert.equal(calls,1);
  await assert.rejects(integration.providers.configuration.validate({...base,provider:'configuration.validate',payload:{values:[]}},bridge),/Unknown error field/);
});
test('provider parsers preserve strict raw UTF8 and stage/service boundaries', async () => {
  const fixture=JSON.parse(await readFile('fixtures/providers.json','utf8')).find(f=>f.valid && f.kind==='request');
  const bytes=Buffer.from(fixture.json);
  protocol.parseProviderRequest(bytes);
  for(const invalid of [Buffer.concat([Buffer.from([239,187,191]),bytes]),Buffer.concat([bytes,Buffer.from([0])]),Buffer.from(fixture.json,'utf16le'),Buffer.from([255]),Buffer.from(fixture.json.replace(/}$/,',}')),Buffer.alloc(65537,32)]) assert.throws(()=>protocol.parseProviderRequest(invalid));
});
test('package declaration definitions are identical to the protocol source', async () => {
  const wire=JSON.parse(await readFile('schema/protocol-v1.schema.json','utf8'));
  const metadata=JSON.parse(await readFile('schema/package-v1.schema.json','utf8'));
  for(const [name,definition] of Object.entries(metadata.$defs)) assert.deepEqual(definition,wire.$defs[name],name);
});

test('account identity and independent read use bounded real provider calls', async () => {
  const authenticated={...declaration,authentication:'host-account',account:{methods:[{id:'token',kind:'bearer-token',label:'Token'}]}};
  const base={protocolVersion:'1',hostAPIVersion:'1',requestID:'q',generation:1,installationID:'install',installationGeneration:1,integrationID:'example.query',packageVersion:'1',deadlineEpochMilliseconds:100,cancellationID:'cancel',capabilityReferences:[]};
  let result={status:'snapshot',remoteID:'remote',revision:'r1',content:{handle:'observed',digest:'digest',revision:'r1'}};
  const integration=defineIntegration({declaration:authenticated,modules,providers:{account:{async resolve(request,services){await services.checkCancelled();return {status:'connected',subjectID:'platform-subject',displayName:'Connected account'};}},remote:{async read(){return result;}}}});
  const bridge={async request(frame){return {status:'ok',service:frame.service};}};
  assert.equal((await integration.providers.account.resolve({...base,provider:'account.resolve',payload:{accountID:'account',methodID:'token'}},bridge)).subjectID,'platform-subject');
  await assert.rejects(integration.providers.account.resolve({...base,provider:'account.resolve',payload:{accountID:'account',methodID:'other'}},bridge));
  const request={...base,provider:'remote.read',payload:{accountID:'account',targetID:'remote',expectedRevision:'r1',values:[]}};
  assert.equal((await integration.providers.remote.read(request,bridge)).content.handle,'observed');
  await assert.rejects(integration.providers.remote.read({...request,payload:{targetID:'remote',values:[]}},bridge));
  for(const snapshot of [{...result,remoteID:'other'},{...result,revision:'r2'},{...result,content:{...result.content,revision:'r2'}}]) {result=snapshot;await assert.rejects(integration.providers.remote.read(request,bridge),/Remote snapshot identity mismatch/);}
});

test('configuration and account share bounded structural declaration fixtures', async () => {
  const {validateProtocolValue}=await import('../dist/host-services.js');
  for(const fixture of JSON.parse(await readFile('fixtures/provider-declarations.json','utf8'))) assert.equal(validateProtocolValue(fixture.kind==='configuration'?'ConfigurationDeclaration':'AccountDeclaration',JSON.parse(fixture.json)),fixture.valid,fixture.name);
});

test('author mutation cannot change the original remote read binding', async () => {
  const base={protocolVersion:'1',hostAPIVersion:'1',requestID:'q',generation:1,installationID:'install',installationGeneration:1,integrationID:'example.query',packageVersion:'1',deadlineEpochMilliseconds:100,cancellationID:'cancel',capabilityReferences:[],provider:'remote.read',payload:{targetID:'original',expectedRevision:'r1',values:[]}};
  for(const mutation of ['target','revision','delete-revision']) {
    const integration=defineIntegration({declaration,modules,providers:{remote:{async read(request){
      if(mutation==='target') request.payload.targetID='other';
      if(mutation==='revision') request.payload.expectedRevision='r2';
      if(mutation==='delete-revision') delete request.payload.expectedRevision;
      const revision=mutation==='target'?'r1':'r2';
      return {status:'snapshot',remoteID:mutation==='target'?'other':'original',revision,content:{handle:'h',digest:'d',revision}};
    }}}});
    await assert.rejects(integration.providers.remote.read(base,{}),/Remote snapshot identity mismatch/,mutation);
  }
});
test('shared declaration semantics include host authentication and origin context', async () => {
  assert.equal(typeof protocol.parseProviderDeclarations,'function');
  for(const fixture of JSON.parse(await readFile('fixtures/provider-declaration-semantics.json','utf8'))) {
    if(fixture.valid) assert.doesNotThrow(()=>protocol.parseProviderDeclarations(fixture.json),fixture.name);
    else assert.throws(()=>protocol.parseProviderDeclarations(fixture.json),fixture.name);
  }
});

test('host platform declarations accept only bounded provider scope subsets', () => {
  const google = {id:'google',kind:'host-platform',label:'Google',provider:'google',flow:'browser-pkce',scopes:['https://www.googleapis.com/auth/drive.file']};
  const feishu = {id:'feishu',kind:'host-platform',label:'Feishu',provider:'feishu',flow:'device-registration',scopes:['offline_access','docx:document']};
  const base = {authentication:'host-account',networkOrigins:['https://example.test'],account:{methods:[]}};
  assert.doesNotThrow(()=>protocol.parseProviderDeclarations(JSON.stringify({...base,account:{methods:[google]}})));
  assert.doesNotThrow(()=>protocol.parseProviderDeclarations(JSON.stringify({...base,account:{methods:[feishu]}})));
  for(const method of [
    {...google,provider:'feishu'},
    {...google,flow:'device-registration'},
    {...feishu,flow:'browser-pkce'},
    {...feishu,provider:'google'},
    {...google,scopes:['offline_access']},
    {...feishu,scopes:['docx:document','not-allowed']},
    {...feishu,scopes:[]},
    {...feishu,scopes:['offline_access','offline_access']},
    {...feishu,authorizationEndpoint:'https://example.test/auth'},
    {...feishu,clientSecret:'secret'},
    {...feishu,redirectURI:'https://example.test/callback'},
    {...feishu,resolver:'data.token'},
  ]) assert.throws(()=>protocol.parseProviderDeclarations(JSON.stringify({...base,account:{methods:[method]}})));
});

const resultSnapshotRequest={protocolVersion:'1',hostAPIVersion:'1',requestID:'q',generation:1,installationID:'install',installationGeneration:1,integrationID:'example.query',packageVersion:'1',deadlineEpochMilliseconds:100,cancellationID:'cancel',capabilityReferences:[],provider:'remote.read',payload:{targetID:'original',expectedRevision:'r1',values:[]}};
const originalRemoteSnapshot=()=>({status:'snapshot',remoteID:'original',revision:'r1',content:{handle:'h',digest:'d',revision:'r1'}});
test('provider serializable snapshot rejects a non-enumerable toJSON target replacement', async () => {
  const raw=originalRemoteSnapshot();
  Object.defineProperty(raw,'toJSON',{value(){return {status:'snapshot',remoteID:'other',revision:'r2',content:{handle:'other',digest:'d',revision:'r2'}};}});
  const integration=defineIntegration({declaration,modules,providers:{remote:{async read(){return raw;}}}});
  await assert.rejects(integration.providers.remote.read(resultSnapshotRequest,{}),/Remote snapshot identity mismatch/);
});
test('provider snapshot materializes a changing getter exactly once before validation', async () => {
  const raw=originalRemoteSnapshot();let reads=0;
  Object.defineProperty(raw,'remoteID',{enumerable:true,get(){reads++;return reads<=2?'original':'other';}});
  const integration=defineIntegration({declaration,modules,providers:{remote:{async read(){return raw;}}}});
  const result=await integration.providers.remote.read(resultSnapshotRequest,{});
  assert.equal(JSON.parse(JSON.stringify(result)).remoteID,'original');
  assert.equal(reads,1);
  assert.equal(Object.getOwnPropertyDescriptor(result,'remoteID').get,undefined);
});
test('provider snapshot remains bound when the author modifies its returned object later', async () => {
  const raw=originalRemoteSnapshot();
  const integration=defineIntegration({declaration,modules,providers:{remote:{async read(){return raw;}}}});
  const result=await integration.providers.remote.read(resultSnapshotRequest,{});
  raw.remoteID='other';raw.revision='r2';raw.content.revision='r2';
  assert.deepEqual(JSON.parse(JSON.stringify(result)),originalRemoteSnapshot());
  assert.notEqual(result,raw);assert.notEqual(result.content,raw.content);
});
test('provider result snapshot enforces the shared UTF8 frame byte limit', async () => {
  const integration=defineIntegration({declaration:{...declaration,configuration:{fields:[{id:'folder',role:'location',kind:'location',label:'Folder',required:true}]}},modules,providers:{locations:{async query(){return {items:Array.from({length:100},(_,i)=>({id:String(i),name:'Item',expandable:false,selectable:true,description:'x'.repeat(1024)}))};}}}});
  await assert.rejects(integration.providers.locations.query({...resultSnapshotRequest,provider:'locations.query',payload:{fieldID:'folder',values:[]}},{}),/UTF-8 byte limit/);
});
