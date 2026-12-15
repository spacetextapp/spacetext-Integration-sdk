import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import * as protocol from '../dist/protocol-node.js';
import { createSyncChildReceipt, createSyncPlanProposal, createSyncVerifyResult } from '../dist/index.js';

const fixtures = JSON.parse(await readFile('fixtures/contract.json', 'utf8'));
const fixture = name => {
  const value = fixtures.find(item => item.name === name);
  assert.ok(value, `Missing fixture: ${name}`);
  return value;
};
const object = name => JSON.parse(fixture(name).json);
const clone = value => structuredClone(value);
const parse = (name, value) => JSON.stringify(value);

function dependentApplyRequest() {
  const request = object('sync-apply-request');
  const confirmed = object('sync-apply-response').payload;
  const plannedSecond = clone(request.payload.plan.children[0]);
  plannedSecond.childID = 'child-2';
  plannedSecond.slotID = 'slot-2';
  plannedSecond.parameterDigest = 'e'.repeat(64);
  plannedSecond.target = { kind: 'prior-result', childID: 'child-1', field: 'remoteID' };
  plannedSecond.precondition = {
    kind: 'version',
    version: { kind: 'prior-result', childID: 'child-1', field: 'writtenVersion' }
  };
  plannedSecond.body = {
    kind: 'derived',
    sources: [clone(plannedSecond.sources[0])],
    mappingVersion: '1',
    predecessors: [{ childID: 'child-1', fields: ['remoteID', 'writtenVersion'] }],
    maximumBytes: 1048576
  };
  request.payload.plan.children.push(plannedSecond);
  const current = request.payload.child;
  current.childID = 'child-2';
  current.slotID = 'slot-2';
  current.target = { kind: 'fixed', id: confirmed.remoteID };
  current.precondition = { kind: 'version', version: { kind: 'fixed', value: confirmed.writtenVersion } };
  current.body = clone(plannedSecond.body);
  request.payload.acceptedPredecessors = [clone(confirmed)];
  return { request, confirmed };
}

function parserFor(document) {
  if (document.module !== 'sync') throw new Error('Not a sync frame');
  if (document.phase === 'prepare') return document.direction === 'request' ? protocol.parseSyncPrepareRequest : protocol.parseSyncPrepareResponse;
  if (document.phase === 'apply') return document.direction === 'request' ? protocol.parseSyncApplyRequest : protocol.parseSyncApplyResponse;
  if (document.phase === 'verify') return document.direction === 'request' ? protocol.parseSyncVerifyRequest : protocol.parseSyncVerifyResponse;
  throw new Error('Unknown sync phase');
}

test('all shared sync fixtures use the matching strict entry point', () => {
  for (const item of fixtures.filter(entry => entry.name.startsWith('sync-'))) {
    const document = JSON.parse(item.json);
    const parseSync = document.module === 'sync' ? parserFor(document) : protocol.parseSyncPrepareRequest;
    assert.equal(typeof parseSync, 'function');
    if (item.valid) assert.doesNotThrow(() => parseSync(item.json), item.name);
    else assert.throws(() => parseSync(item.json), item.name);
  }
});

test('sync parsers preserve strict raw wire input and reject cross-stage frames', () => {
  const raw = fixture('sync-prepare-analyze-request').json;
  protocol.parseSyncPrepareRequest(Buffer.from(raw));
  for (const invalid of [
    Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), Buffer.from(raw)]),
    Buffer.from(`${raw}\0`),
    Buffer.from([0xff]),
    Buffer.from(raw, 'utf16le'),
    Buffer.from(raw.replace(/}$/, ',}')),
    Buffer.alloc(65537, 32)
  ]) {
    assert.throws(() => protocol.parseSyncPrepareRequest(invalid));
  }
  const surrogate = JSON.parse(raw);
  surrogate.callID = '\ud800';
  assert.throws(() => protocol.parseSyncPrepareRequest(JSON.stringify(surrogate)));
  assert.equal(protocol.parseSyncPrepareRequest(parse('emoji', { ...JSON.parse(raw), callID: '😀' })).callID, '😀');
  assert.throws(() => protocol.parseSyncPrepareRequest(fixture('sync-prepare-plan-write-response').json));
  assert.throws(() => protocol.parseSyncApplyRequest(fixture('sync-verify-request').json));
  assert.throws(() => protocol.parseSyncVerifyResponse(fixture('sync-apply-response').json));
});

test('prepare requests and responses bind analysis, resolution and native plan context', () => {
  const materialize = object('sync-prepare-materialize-request');
  const writeResponse = object('sync-prepare-plan-write-response');
  const childrenResponse = object('sync-prepare-plan-children-response');
  const localResponse = object('sync-prepare-plan-local-response');
  protocol.parseSyncPrepareRequest(parse('materialize', materialize));
  protocol.parseSyncPrepareResponse(parse('write', writeResponse), materialize);
  protocol.parseSyncPrepareResponse(parse('children', childrenResponse), materialize);
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('local effect', localResponse), materialize));

  const wrongContext = clone(materialize);
  wrongContext.payload.planContext.operationID = 'other-operation';
  assert.throws(() => protocol.parseSyncPrepareRequest(parse('wrong context', wrongContext)));
  const wrongResolution = clone(materialize);
  wrongResolution.payload.resolution.analysisID = 'other-analysis';
  assert.throws(() => protocol.parseSyncPrepareRequest(parse('wrong resolution', wrongResolution)));
  const changedPlan = clone(writeResponse);
  changedPlan.payload.plan.planID = 'other-plan';
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('changed plan', changedPlan), materialize));

  const noChange = object('sync-prepare-no-change-response');
  protocol.parseSyncPrepareResponse(parse('no change', noChange), materialize);
  noChange.payload.analysisGeneration = 2;
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('wrong analysis', noChange), materialize));

  const duplicateSlot = clone(childrenResponse);
  duplicateSlot.payload.plan.children.push(clone(duplicateSlot.payload.plan.children[0]));
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('duplicate slot', duplicateSlot)));
  const wrongEnvelope = clone(writeResponse);
  wrongEnvelope.payload.plan.operationID = 'other-operation';
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('plan envelope', wrongEnvelope)));
});

test('prepare keeps baseline pairs, stage results and remote plan writes coherent', () => {
  const analyze = object('sync-prepare-analyze-request');
  const withBase = clone(analyze);
  withBase.payload.input.baseLocal = clone(withBase.payload.input.local);
  assert.throws(() => protocol.parseSyncPrepareRequest(parse('one base', withBase)));
  withBase.payload.input.baseRemote = clone(withBase.payload.input.remote);
  protocol.parseSyncPrepareRequest(parse('paired bases', withBase));

  const comparison = {
    ...clone(withBase),
    direction: 'response',
    payload: {
      kind: 'comparison',
      analysisID: withBase.payload.analysisID,
      analysisGeneration: withBase.payload.analysisGeneration,
      inputDigest: withBase.payload.inputDigest,
      representations: clone(withBase.payload.input),
      mapping: { kind: 'identity' }
    }
  };
  protocol.parseSyncPrepareResponse(parse('comparison', comparison), withBase);
  const oneBaseComparison = clone(comparison);
  delete oneBaseComparison.payload.representations.baseRemote;
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('one base comparison', oneBaseComparison)));

  const materialize = object('sync-prepare-materialize-request');
  const writeResponse = object('sync-prepare-plan-write-response');
  const childrenResponse = object('sync-prepare-plan-children-response');
  const localResponse = object('sync-prepare-plan-local-response');
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('plan after analyze', writeResponse), analyze));
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('comparison after materialize', comparison), materialize));

  protocol.parseSyncPrepareResponse(parse('local plan', localResponse));
  const missingWrite = clone(writeResponse);
  delete missingWrite.payload.plan.write;
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('remote plan without write', missingWrite)));
  const bothForms = clone(writeResponse);
  bothForms.payload.plan.children = clone(childrenResponse.payload.plan.children);
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('remote plan with write and children', bothForms)));
  const emptyRemote = clone(childrenResponse);
  emptyRemote.payload.plan.children = [];
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('remote plan without children', emptyRemote)));
  const localWithWrite = clone(localResponse);
  localWithWrite.payload.plan.write = clone(writeResponse.payload.plan.write);
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('local plan with write', localWithWrite)));
  const localWithChildren = clone(localResponse);
  localWithChildren.payload.plan.children = clone(childrenResponse.payload.plan.children);
  assert.throws(() => protocol.parseSyncPrepareResponse(parse('local plan with children', localWithChildren)));
});

test('apply requests bind the current child and exact accepted predecessor receipts', () => {
  const request = object('sync-apply-request');
  const previousReceipt = object('sync-apply-response').payload;
  protocol.parseSyncApplyRequest(parse('apply', request));

  const { request: withPredecessor } = dependentApplyRequest();
  protocol.parseSyncApplyRequest(parse('with predecessor', withPredecessor));
  const claimSpecificBinding = clone(withPredecessor);
  claimSpecificBinding.payload.acceptedPredecessors[0].writeBinding.bindingID = 'claim-1';
  protocol.parseSyncApplyRequest(parse('claim-specific binding', claimSpecificBinding));

  const bodyOnly = clone(withPredecessor);
  bodyOnly.payload.plan.children[1].target = { kind: 'fixed', id: 'target-1' };
  bodyOnly.payload.plan.children[1].precondition = { kind: 'version', version: { kind: 'fixed', value: '1' } };
  bodyOnly.payload.child.target = { kind: 'fixed', id: 'target-1' };
  bodyOnly.payload.child.precondition = { kind: 'version', version: { kind: 'fixed', value: '1' } };
  bodyOnly.payload.acceptedPredecessors = [];
  assert.throws(() => protocol.parseSyncApplyRequest(parse('missing body predecessor', bodyOnly)));
  bodyOnly.payload.acceptedPredecessors = [clone(previousReceipt)];
  protocol.parseSyncApplyRequest(parse('body predecessor', bodyOnly));

  const duplicateChild = clone(request);
  duplicateChild.payload.plan.children.push({ ...clone(duplicateChild.payload.plan.children[0]), slotID: 'slot-2' });
  assert.throws(() => protocol.parseSyncApplyRequest(parse('duplicate child', duplicateChild)));
  const duplicateSlot = clone(request);
  duplicateSlot.payload.plan.children.push({ ...clone(duplicateSlot.payload.plan.children[0]), childID: 'child-2' });
  assert.throws(() => protocol.parseSyncApplyRequest(parse('duplicate slot', duplicateSlot)));

  for (const [name, mutate] of [
    ['operation', frame => { frame.payload.plan.operationID = 'other-operation'; }],
    ['child id', frame => { frame.payload.child.childID = 'child-2'; }],
    ['slot', frame => { frame.payload.child.slotID = 'slot-2'; }],
    ['target', frame => { frame.payload.child.target.id = 'target-2'; }],
    ['method', frame => { frame.payload.child.method = 'POST'; }],
    ['precondition', frame => { frame.payload.child.precondition.version.value = '2'; }],
    ['missing child', frame => { frame.payload.child.childID = 'child-2'; frame.payload.child.slotID = 'slot-2'; }],
    ['later reference', frame => { frame.payload.plan.children[0].target = { kind: 'prior-result', childID: 'child-2', field: 'remoteID' }; }]
  ]) {
    const invalid = clone(request);
    mutate(invalid);
    assert.throws(() => protocol.parseSyncApplyRequest(parse(name, invalid)), name);
  }

  const unreferenced = clone(request);
  const unreferencedChild = clone(unreferenced.payload.plan.children[0]);
  unreferencedChild.childID = 'child-2';
  unreferencedChild.slotID = 'slot-2';
  unreferenced.payload.plan.children.push(unreferencedChild);
  const unreferencedCurrent = clone(unreferenced.payload.child);
  unreferencedCurrent.childID = 'child-2';
  unreferencedCurrent.slotID = 'slot-2';
  unreferenced.payload.child = unreferencedCurrent;
  unreferenced.payload.acceptedPredecessors = [clone(previousReceipt)];
  assert.throws(() => protocol.parseSyncApplyRequest(parse('unreferenced predecessor', unreferenced)));

  for (const [name, mutate] of [
    ['missing predecessor', frame => { frame.payload.acceptedPredecessors = []; }],
    ['duplicate predecessor', frame => { frame.payload.acceptedPredecessors.push(clone(previousReceipt)); }],
    ['current predecessor', frame => { frame.payload.acceptedPredecessors[0].childID = 'child-2'; frame.payload.acceptedPredecessors[0].writeBinding.childID = 'child-2'; }],
    ['unknown predecessor', frame => { frame.payload.acceptedPredecessors[0].childID = 'child-9'; frame.payload.acceptedPredecessors[0].writeBinding.childID = 'child-9'; }],
    ['binding child', frame => { frame.payload.acceptedPredecessors[0].writeBinding.childID = 'child-2'; }],
    ['binding plan digest', frame => { frame.payload.acceptedPredecessors[0].writeBinding.planDigest = '1'.repeat(64); }],
    ['reconciliation', frame => { frame.payload.acceptedPredecessors[0].reconciliation = { operationID: 'other-operation', token: 'token-2' }; }],
    ['missing remote ID', frame => { delete frame.payload.acceptedPredecessors[0].remoteID; }],
    ['missing written version', frame => { delete frame.payload.acceptedPredecessors[0].writtenVersion; }],
    ['resolved target', frame => { frame.payload.child.target.id = 'remote-2'; }],
    ['resolved precondition', frame => { frame.payload.child.precondition.version.value = '3'; }]
  ]) {
    const invalid = clone(withPredecessor);
    mutate(invalid);
    assert.throws(() => protocol.parseSyncApplyRequest(parse(name, invalid)), name);
  }
});

test('apply responses require host bindings that match the current child and plan', () => {
  const request = object('sync-apply-request');
  const confirmed = object('sync-apply-response');
  protocol.parseSyncApplyResponse(parse('confirmed', confirmed), request);
  protocol.parseSyncApplyResponse(parse('unclaimed', object('sync-apply-response-not-written-unclaimed')), request);

  const wrongStandalone = clone(confirmed);
  wrongStandalone.payload.writeBinding.childID = 'child-2';
  assert.throws(() => protocol.parseSyncApplyResponse(parse('binding child', wrongStandalone)));
  const claimSpecific = clone(confirmed);
  claimSpecific.payload.writeBinding.bindingID = 'claim-1';
  protocol.parseSyncApplyResponse(parse('claim-specific binding', claimSpecific), request);
  const wrongReconciliation = object('sync-apply-response-unknown');
  wrongReconciliation.payload.reconciliation.operationID = 'other-operation';
  assert.throws(() => protocol.parseSyncApplyResponse(parse('reconciliation', wrongReconciliation)));

  for (const [name, mutate] of [
    ['receipt child', frame => { frame.payload.childID = 'child-2'; frame.payload.writeBinding.childID = 'child-2'; }],
    ['plan digest', frame => { frame.payload.writeBinding.planDigest = '1'.repeat(64); }],
    ['call id', frame => { frame.callID = 'call-other'; }]
  ]) {
    const invalid = clone(confirmed);
    mutate(invalid);
    assert.throws(() => protocol.parseSyncApplyResponse(parse(name, invalid), request), name);
  }
});

test('final sync plans keep effects aligned with their write children', () => {
  const request = object('sync-verify-request');
  const local = clone(request);
  local.payload.plan.effect = 'local';
  delete local.payload.plan.write;
  local.payload.plan.children = [];
  local.payload.childFacts = [];
  protocol.parseSyncVerifyRequest(parse('local final plan', local));

  const localWithWrite = clone(local);
  localWithWrite.payload.plan.write = clone(request.payload.plan.write);
  assert.throws(() => protocol.parseSyncVerifyRequest(parse('local final plan with write', localWithWrite)));

  const remoteWithoutChildren = clone(request);
  remoteWithoutChildren.payload.plan.effect = 'remote';
  remoteWithoutChildren.payload.plan.children = [];
  remoteWithoutChildren.payload.childFacts = [];
  assert.throws(() => protocol.parseSyncVerifyRequest(parse('remote final plan without children', remoteWithoutChildren)));
});

test('verify requests and responses reject duplicate, foreign and forged child facts', () => {
  const request = object('sync-verify-request');
  const response = object('sync-verify-response');
  protocol.parseSyncVerifyRequest(parse('verify request', request));
  protocol.parseSyncVerifyResponse(parse('verify response', response), request);

  const duplicateRequest = clone(request);
  duplicateRequest.payload.childFacts.push(clone(duplicateRequest.payload.childFacts[0]));
  assert.throws(() => protocol.parseSyncVerifyRequest(parse('duplicate request fact', duplicateRequest)));
  const foreignRequest = clone(request);
  foreignRequest.payload.childFacts[0].childID = 'child-9';
  foreignRequest.payload.childFacts[0].writeBinding.childID = 'child-9';
  assert.throws(() => protocol.parseSyncVerifyRequest(parse('foreign request fact', foreignRequest)));
  const parameterRequest = clone(request);
  parameterRequest.payload.childFacts[0].parameterDigest = '1'.repeat(64);
  assert.throws(() => protocol.parseSyncVerifyRequest(parse('parameter digest', parameterRequest)));
  const bindingIDRequest = clone(request);
  bindingIDRequest.payload.childFacts[0].writeBinding.bindingID = 'binding-2';
  protocol.parseSyncVerifyRequest(parse('claim-specific binding', bindingIDRequest));

  const duplicateResponse = clone(response);
  duplicateResponse.payload.childFacts.push(clone(duplicateResponse.payload.childFacts[0]));
  assert.throws(() => protocol.parseSyncVerifyResponse(parse('duplicate response fact', duplicateResponse)));
  const foreignResponse = clone(response);
  foreignResponse.payload.childFacts[0].childID = 'child-9';
  foreignResponse.payload.childFacts[0].writeBinding.childID = 'child-9';
  assert.throws(() => protocol.parseSyncVerifyResponse(parse('foreign response fact', foreignResponse), request));
  const changedBinding = clone(response);
  changedBinding.payload.childFacts[0].writeBinding.resolvedParameterDigest = '1'.repeat(64);
  assert.throws(() => protocol.parseSyncVerifyResponse(parse('changed binding', changedBinding), request));

  const droppedBinding = clone(response);
  droppedBinding.payload.childFacts = [{ childID: 'child-1', fact: 'not-started' }];
  assert.throws(() => protocol.parseSyncVerifyResponse(parse('dropped claimed binding', droppedBinding), request));

  const withPlanChild = clone(request);
  const secondChild = clone(withPlanChild.payload.plan.children[0]);
  secondChild.childID = 'child-2';
  secondChild.slotID = 'slot-2';
  withPlanChild.payload.plan.children.push(secondChild);
  const unrequested = clone(response);
  unrequested.payload.childFacts = [{ childID: 'child-2', fact: 'not-started' }];
  assert.throws(() => protocol.parseSyncVerifyResponse(parse('unrequested response fact', unrequested), withPlanChild));

  const unknownRequest = clone(request);
  unknownRequest.payload.childFacts[0].fact = 'unknown';
  protocol.parseSyncVerifyRequest(parse('unknown request fact', unknownRequest));
  protocol.parseSyncVerifyResponse(parse('reconciled status', response), unknownRequest);
});

test('verify child facts enforce one plan digest across all claimed children', () => {
  const request = object('sync-verify-request');
  const secondChild = clone(request.payload.plan.children[0]);
  secondChild.childID = 'child-2';
  secondChild.slotID = 'slot-2';
  request.payload.plan.children.push(secondChild);
  const secondFact = clone(request.payload.childFacts[0]);
  secondFact.childID = 'child-2';
  secondFact.writeBinding.childID = 'child-2';
  secondFact.writeBinding.bindingID = 'binding-2';
  request.payload.childFacts.push(secondFact);
  protocol.parseSyncVerifyRequest(parse('same digest', request));
  const duplicateBinding = clone(request);
  duplicateBinding.payload.childFacts[1].writeBinding.bindingID = duplicateBinding.payload.childFacts[0].writeBinding.bindingID;
  assert.throws(() => protocol.parseSyncVerifyRequest(parse('duplicate binding id', duplicateBinding)));
  secondFact.writeBinding.planDigest = '1'.repeat(64);
  assert.throws(() => protocol.parseSyncVerifyRequest(parse('mixed digest', request)));
  const response = { ...object('sync-verify-response'), payload: { childFacts: [clone(request.payload.childFacts[0]), clone(request.payload.childFacts[1])], currentTarget: 'matches-plan' } };
  assert.throws(() => protocol.parseSyncVerifyResponse(parse('mixed response', response)));
});

test('author helpers build executable proposals, receipts and verification results', () => {
  const materialize = object('sync-prepare-materialize-request');
  const writtenPlan = object('sync-prepare-plan-write-response').payload.plan;
  const proposal = createSyncPlanProposal(materialize, {
    localCandidate: writtenPlan.localCandidate,
    preparedContent: writtenPlan.preparedContent,
    summary: writtenPlan.summary,
    losses: writtenPlan.losses,
    write: writtenPlan.write
  });
  assert.deepEqual(proposal, writtenPlan);
  assert.throws(() => createSyncPlanProposal(object('sync-prepare-analyze-request'), { localCandidate: writtenPlan.localCandidate, preparedContent: writtenPlan.preparedContent, summary: 'Plan' }));
  assert.throws(() => createSyncPlanProposal(materialize, {
    localCandidate: writtenPlan.localCandidate,
    preparedContent: writtenPlan.preparedContent,
    summary: writtenPlan.summary,
    extra: true
  }));
  const badChildren = clone(object('sync-prepare-plan-children-response').payload.plan.children);
  badChildren[0].childID = 'child-1';
  assert.throws(() => createSyncPlanProposal(materialize, {
    localCandidate: writtenPlan.localCandidate,
    preparedContent: writtenPlan.preparedContent,
    summary: writtenPlan.summary,
    children: badChildren
  }));
  const localMaterialize = clone(materialize);
  localMaterialize.payload.resolution.effect = 'local';
  assert.doesNotThrow(() => createSyncPlanProposal(localMaterialize, {
    localCandidate: writtenPlan.localCandidate,
    preparedContent: writtenPlan.preparedContent,
    summary: writtenPlan.summary
  }));
  assert.throws(() => createSyncPlanProposal(localMaterialize, {
    localCandidate: writtenPlan.localCandidate,
    preparedContent: writtenPlan.preparedContent,
    summary: writtenPlan.summary,
    write: writtenPlan.write
  }));
  assert.throws(() => createSyncPlanProposal(materialize, {
    localCandidate: writtenPlan.localCandidate,
    preparedContent: writtenPlan.preparedContent,
    summary: writtenPlan.summary,
    write: writtenPlan.write,
    children: clone(object('sync-prepare-plan-children-response').payload.plan.children)
  }));
  assert.throws(() => createSyncPlanProposal(materialize, {
    localCandidate: writtenPlan.localCandidate,
    preparedContent: writtenPlan.preparedContent,
    summary: writtenPlan.summary,
    children: []
  }));

  const applyRequest = object('sync-apply-request');
  const confirmed = object('sync-apply-response').payload;
  const http = { writeBinding: confirmed.writeBinding };
  assert.deepEqual(createSyncChildReceipt(applyRequest, http, {
    fact: 'confirmed',
    remoteID: confirmed.remoteID,
    writtenVersion: confirmed.writtenVersion
  }), confirmed);
  const unknown = object('sync-apply-response-unknown').payload;
  assert.deepEqual(createSyncChildReceipt(applyRequest, http, {
    fact: 'unknown',
    reconciliation: unknown.reconciliation
  }), unknown);
  assert.deepEqual(createSyncChildReceipt(applyRequest, {}, {
    fact: 'not-written',
    reason: 'Write not claimed'
  }), object('sync-apply-response-not-written-unclaimed').payload);
  assert.deepEqual(createSyncChildReceipt(applyRequest, http, { fact: 'not-written' }), object('sync-apply-response-not-written-claimed-minimal').payload);
  const claimedNotWritten = createSyncChildReceipt(applyRequest, http, {
    fact: 'not-written',
    reason: 'Version mismatch',
    reconciliation: { operationID: applyRequest.operationID, token: 'token-2' },
    observationDigest: '5'.repeat(64)
  });
  assert.equal(claimedNotWritten.fact, 'not-written');
  assert.deepEqual(claimedNotWritten.reconciliation, { operationID: applyRequest.operationID, token: 'token-2' });
  assert.equal(claimedNotWritten.observationDigest, '5'.repeat(64));
  assert.throws(() => createSyncChildReceipt(applyRequest, {}, { fact: 'confirmed' }));
  assert.throws(() => createSyncChildReceipt(applyRequest, http, { fact: 'unknown', remoteID: 'remote-1' }));
  assert.throws(() => createSyncChildReceipt(applyRequest, http, { fact: 'unknown', reconciliation: { operationID: 'other-operation', token: 'token-2' } }));
  assert.throws(() => createSyncChildReceipt(applyRequest, {}, { fact: 'not-written' }));
  assert.throws(() => createSyncChildReceipt(applyRequest, {}, {
    fact: 'not-written',
    reason: 'Write not claimed',
    reconciliation: { operationID: applyRequest.operationID, token: 'token-2' }
  }));
  const claimSpecificReceipt = createSyncChildReceipt(applyRequest, {
    writeBinding: { ...confirmed.writeBinding, bindingID: 'claim-1' }
  }, { fact: 'confirmed', remoteID: confirmed.remoteID, writtenVersion: confirmed.writtenVersion });
  assert.equal(claimSpecificReceipt.writeBinding.bindingID, 'claim-1');
  assert.throws(() => createSyncChildReceipt(applyRequest, http, { fact: 'not-written', reason: 'retry', extra: true }));
  const invalidApplyRequest = dependentApplyRequest().request;
  invalidApplyRequest.payload.acceptedPredecessors = [];
  assert.throws(() => createSyncChildReceipt(invalidApplyRequest, http, { fact: 'confirmed' }));

  const verifyRequest = object('sync-verify-request');
  const verifyResult = object('sync-verify-response').payload;
  assert.deepEqual(createSyncVerifyResult(verifyRequest, {
    childFacts: verifyResult.childFacts,
    currentTarget: verifyResult.currentTarget,
    remoteID: verifyResult.remoteID,
    observedVersion: verifyResult.observedVersion
  }), verifyResult);
  const forged = clone(verifyResult);
  forged.childFacts[0].writeBinding.resolvedParameterDigest = '1'.repeat(64);
  assert.throws(() => createSyncVerifyResult(verifyRequest, { childFacts: forged.childFacts, currentTarget: 'matches-plan' }));
  const duplicate = clone(verifyResult);
  duplicate.childFacts.push(clone(duplicate.childFacts[0]));
  assert.throws(() => createSyncVerifyResult(verifyRequest, { childFacts: duplicate.childFacts, currentTarget: 'matches-plan' }));
  assert.throws(() => createSyncVerifyResult(verifyRequest, {
    childFacts: [{ childID: 'child-1', fact: 'not-started' }],
    currentTarget: 'unknown'
  }));
  assert.throws(() => createSyncVerifyResult(verifyRequest, { childFacts: verifyResult.childFacts, currentTarget: 'matches-plan', extra: true }));
  const invalidVerifyRequest = clone(verifyRequest);
  invalidVerifyRequest.payload.childFacts.push(clone(invalidVerifyRequest.payload.childFacts[0]));
  assert.throws(() => createSyncVerifyResult(invalidVerifyRequest, {
    childFacts: verifyResult.childFacts,
    currentTarget: 'matches-plan'
  }));
  const unrequestedVerifyRequest = clone(verifyRequest);
  const unrequestedChild = clone(unrequestedVerifyRequest.payload.plan.children[0]);
  unrequestedChild.childID = 'child-2';
  unrequestedChild.slotID = 'slot-2';
  unrequestedVerifyRequest.payload.plan.children.push(unrequestedChild);
  assert.throws(() => createSyncVerifyResult(unrequestedVerifyRequest, {
    childFacts: [{ childID: 'child-2', fact: 'not-started' }],
    currentTarget: 'unknown'
  }));
  const unknownVerifyRequest = clone(verifyRequest);
  unknownVerifyRequest.payload.childFacts[0].fact = 'unknown';
  assert.deepEqual(createSyncVerifyResult(unknownVerifyRequest, {
    childFacts: verifyResult.childFacts,
    currentTarget: verifyResult.currentTarget,
    remoteID: verifyResult.remoteID,
    observedVersion: verifyResult.observedVersion
  }), verifyResult);
});
