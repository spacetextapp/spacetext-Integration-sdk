import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { parseEnvelope } from '../dist/protocol-node.js';
import { integration } from '../examples/single-target.mjs';
const cases = JSON.parse(await readFile('fixtures/contract.json','utf8'));
const request = parseEnvelope(cases[0].json);
delete request.payload.accountID;
const { publish } = integration.modules;
function response(request, payload) { return parseEnvelope(JSON.stringify({ ...request, direction: 'response', payload })); }
test('one-way fixed snapshot, unknown write, reconciliation and later editing', async () => {
  let target = { version: 'v1', digest: 'old', content: 'old content' }, writes = 0, lookups = 0;
  const contents = new Map([['snapshot-1','fixed content']]);
  let recorded;
  const ops = {
    async readContent(handle) { assert.ok(contents.has(handle)); return contents.get(handle); },
    async readTarget() {
      const snapshot = { handle: `remote-${target.version}`, digest: target.digest, revision: target.version };
      contents.set(snapshot.handle,target.content);
      return { version:target.version, digest:target.digest, snapshot };
    },
    async conditionalWrite(input) {
      assert.deepEqual(input.precondition, { kind: 'version', version: 'v1' });
      assert.equal(input.content, 'fixed content');
      if (!recorded) {
        writes++;
        target = { version: 'v2', digest: 'sha256:abc', content: input.content };
        recorded = { status: 'confirmed', operationID: input.operationID, remoteID: 'target-1', writtenVersion: 'v2', reconciliation: { operationID: input.operationID, token: 'token' } };
      }
      return { status: 'unknown', operationID: input.operationID, reconciliation: recorded.reconciliation };
    },
    async lookupOperation(operationID, ...tokens) { assert.equal(operationID,request.operationID); assert.equal(tokens.length,0); lookups++; return recorded; },
    async reconcile(operationID, token) { assert.equal(operationID, request.operationID); assert.equal(token, 'token'); return recorded; },
  };
  const prepared = response(request, await publish.prepare(request, ops)).payload;
  assert.equal(prepared.status, 'plan');
  assert.equal('accountID' in prepared.plan, false);
  assert.deepEqual(prepared.plan.preparedContent,request.payload.snapshot);
  assert.equal(writes, 0);
  const applyRequest = parseEnvelope(JSON.stringify({ ...request, phase: 'apply', payload: { plan: prepared.plan, reviewGrantID: 'grant' } }));
  const receipt = response(applyRequest, await publish.apply(applyRequest, ops)).payload;
  assert.equal(receipt.status, 'unknown');
  const verifyRequest = parseEnvelope(JSON.stringify({ ...request, phase: 'verify', payload: { plan: prepared.plan, receipt, localSave: 'saved' } }));
  const verified = response(verifyRequest, await publish.verify(verifyRequest, ops)).payload;
  assert.deepEqual(verified, { originalOperation: 'confirmed', currentTarget: 'matches-plan', remoteID: 'target-1', observedVersion: 'v2', remoteSnapshot: { handle:'remote-v2',digest:'sha256:abc',revision:'v2' } });
  assert.notEqual(verified.remoteSnapshot.handle,prepared.plan.snapshot.handle);
  assert.equal(await ops.readContent(verified.remoteSnapshot.handle),target.content);
  const recoveredRequest = structuredClone(verifyRequest);
  delete recoveredRequest.payload.receipt;
  const recovered = response(recoveredRequest,await publish.verify(recoveredRequest,ops)).payload;
  assert.deepEqual(recovered,verified);
  assert.equal(lookups,1);
  const missingSnapshot = response(verifyRequest,await publish.verify(verifyRequest,{ ...ops,async readTarget() { return { version:target.version,digest:target.digest }; } })).payload;
  assert.equal('remoteSnapshot' in missingSnapshot,false);
  const wrongReceipt = structuredClone(verifyRequest);
  wrongReceipt.payload.receipt.operationID = 'another-operation';
  await assert.rejects(publish.verify(wrongReceipt,ops),/Operation identity mismatch/);
  target = { version: 'v3', digest: 'later-edit', content:'later content' };
  const later = response(verifyRequest, await publish.verify(verifyRequest, ops)).payload;
  assert.equal(later.originalOperation, 'confirmed');
  assert.equal(later.currentTarget, 'changed');
  assert.equal(writes, 1);
  const blocked = response(request, await publish.prepare(request, ops)).payload;
  assert.equal(blocked.status, 'blocked');
  target = { version: 'v3', digest: 'sha256:abc' };
  assert.equal(response(request, await publish.prepare(request, ops)).payload.status, 'no-change');
});
test('apply reads the fixed prepared handle rather than the source snapshot', async () => {
  const plan = parseEnvelope(cases[1].json).payload.plan;
  delete plan.accountID;
  plan.preparedContent = { handle:'prepared-converted',digest:'converted-digest',revision:'prepared-1' };
  const applyRequest = parseEnvelope(JSON.stringify({ ...request,phase:'apply',payload:{ plan,reviewGrantID:'grant' } }));
  const receipt = await publish.apply(applyRequest,{
    async readContent(handle) { assert.equal(handle,'prepared-converted'); return 'converted bytes'; },
    async conditionalWrite(input) { assert.equal(input.content,'converted bytes'); return { status:'not-written',operationID:input.operationID,reason:'mock did not write' }; },
  });
  assert.equal(response(applyRequest,receipt).payload.status,'not-written');
});
