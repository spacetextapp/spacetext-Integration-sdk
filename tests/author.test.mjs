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
  let target = { version: 'v1', digest: 'old' }, writes = 0;
  let recorded;
  const ops = {
    async readContent(handle) { assert.equal(handle, 'snapshot-1'); return 'fixed content'; },
    async readTarget() { return target; },
    async conditionalWrite(input) {
      assert.deepEqual(input.precondition, { kind: 'version', version: 'v1' });
      assert.equal(input.content, 'fixed content');
      if (!recorded) {
        writes++;
        target = { version: 'v2', digest: 'sha256:abc' };
        recorded = { status: 'confirmed', operationID: input.operationID, remoteID: 'target-1', writtenVersion: 'v2', reconciliation: { operationID: input.operationID, token: 'token' } };
      }
      return { status: 'unknown', operationID: input.operationID, reconciliation: recorded.reconciliation };
    },
    async reconcile(operationID, token) { assert.equal(operationID, request.operationID); assert.equal(token, 'token'); return recorded; },
  };
  const prepared = response(request, await publish.prepare(request, ops)).payload;
  assert.equal(prepared.status, 'plan');
  assert.equal('accountID' in prepared.plan, false);
  assert.equal(writes, 0);
  const applyRequest = parseEnvelope(JSON.stringify({ ...request, phase: 'apply', payload: { plan: prepared.plan, reviewGrantID: 'grant' } }));
  const receipt = response(applyRequest, await publish.apply(applyRequest, ops)).payload;
  assert.equal(receipt.status, 'unknown');
  const verifyRequest = parseEnvelope(JSON.stringify({ ...request, phase: 'verify', payload: { plan: prepared.plan, receipt, localSave: 'saved' } }));
  assert.deepEqual(response(verifyRequest, await publish.verify(verifyRequest, ops)).payload, { originalOperation: 'confirmed', currentTarget: 'matches-plan', remoteID: 'target-1', observedVersion: 'v2' });
  target = { version: 'v3', digest: 'later-edit' };
  const later = response(verifyRequest, await publish.verify(verifyRequest, ops)).payload;
  assert.equal(later.originalOperation, 'confirmed');
  assert.equal(later.currentTarget, 'changed');
  assert.equal(writes, 1);
  const blocked = response(request, await publish.prepare(request, ops)).payload;
  assert.equal(blocked.status, 'blocked');
  target = { version: 'v3', digest: 'sha256:abc' };
  assert.equal(response(request, await publish.prepare(request, ops)).payload.status, 'no-change');
});
