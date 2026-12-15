import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseEnvelope } from '@spacetext/integration-sdk/protocol-node';
const input = JSON.parse(readFileSync('input.json','utf8'));
assert.equal(parseEnvelope(JSON.stringify(input)).operationID, '9007199254740993123456789');
for (const invalid of ['\ud800', '\udc00']) assert.throws(() => parseEnvelope(JSON.stringify({ ...input, integrationID: invalid })));
assert.equal(parseEnvelope(JSON.stringify({ ...input, integrationID: '😀' })).integrationID, '😀');
assert.throws(() => parseEnvelope(JSON.stringify({ ...input, unexpectedPermission: true })));

const providers = await import('@spacetext/integration-sdk/protocol-node');
const providerInput = {protocolVersion:'1',hostAPIVersion:'1',requestID:'q',generation:1,installationID:'installation',installationGeneration:1,integrationID:'consumer',packageVersion:'1',provider:'remote.read',deadlineEpochMilliseconds:100,cancellationID:'c',capabilityReferences:[],payload:{targetID:'remote',values:[]}};
providers.parseProviderRequest(JSON.stringify(providerInput));
assert.throws(()=>providers.parseProviderRequest(JSON.stringify({...providerInput,accessToken:'forbidden'})));
assert.throws(()=>providers.parseEnvelope(JSON.stringify(providerInput)));

const contract = JSON.parse(readFileSync('contract.json','utf8'));
const fixture = name => {
  const entry = contract.find(item=>item.name===name);
  assert.ok(entry,`Missing fixture: ${name}`);
  return entry;
};
const syncProtocol = await import('@spacetext/integration-sdk/protocol-node');
for (const name of ['parseSyncPrepareRequest','parseSyncPrepareResponse','parseSyncApplyRequest','parseSyncApplyResponse','parseSyncVerifyRequest','parseSyncVerifyResponse']) {
  assert.equal(typeof syncProtocol[name],'function',name);
}
const sdk = await import('@spacetext/integration-sdk');
for (const name of ['createSyncPlanProposal','createSyncChildReceipt','createSyncVerifyResult']) {
  assert.equal(typeof sdk[name],'function',name);
}

const materialize = syncProtocol.parseSyncPrepareRequest(fixture('sync-prepare-materialize-request').json);
const writeResponse = syncProtocol.parseSyncPrepareResponse(fixture('sync-prepare-plan-write-response').json,materialize);
const expectedPlan = writeResponse.payload.plan;
const proposal = sdk.createSyncPlanProposal(materialize,{
  localCandidate: expectedPlan.localCandidate,
  preparedContent: expectedPlan.preparedContent,
  summary: expectedPlan.summary,
  losses: expectedPlan.losses,
  write: expectedPlan.write
});
assert.deepEqual(proposal,expectedPlan);
assert.throws(()=>sdk.createSyncPlanProposal(materialize,{
  localCandidate: expectedPlan.localCandidate,
  preparedContent: expectedPlan.preparedContent,
  summary: expectedPlan.summary,
  children: []
}));

const applyRequest = syncProtocol.parseSyncApplyRequest(fixture('sync-apply-request').json);
const applyResponse = syncProtocol.parseSyncApplyResponse(fixture('sync-apply-response').json,applyRequest);
assert.deepEqual(sdk.createSyncChildReceipt(applyRequest,applyResponse.payload,{
  fact:'confirmed',
  remoteID:applyResponse.payload.remoteID,
  writtenVersion:applyResponse.payload.writtenVersion
}),applyResponse.payload);
assert.throws(()=>syncProtocol.parseSyncApplyRequest(fixture('sync-verify-request').json));

const verifyRequest = syncProtocol.parseSyncVerifyRequest(fixture('sync-verify-request').json);
const verifyResponse = syncProtocol.parseSyncVerifyResponse(fixture('sync-verify-response').json,verifyRequest);
const verifyResult = verifyResponse.payload;
assert.deepEqual(sdk.createSyncVerifyResult(verifyRequest,{
  childFacts:verifyResult.childFacts,
  currentTarget:verifyResult.currentTarget,
  remoteID:verifyResult.remoteID,
  observedVersion:verifyResult.observedVersion
}),verifyResult);
assert.throws(()=>sdk.createSyncVerifyResult(verifyRequest,{
  childFacts:[],
  currentTarget:'unknown',
  extra:true
}));
