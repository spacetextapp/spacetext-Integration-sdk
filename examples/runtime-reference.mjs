import { integration } from './single-target.mjs';
export async function run() {
  const request = {
    protocolVersion: '1', hostAPIVersion: '1', callID: 'call-1', runID: 'run-1',
    operationID: '9007199254740993123456789', integrationID: 'example.platform',
    packageVersion: '0.0.0-preview.1', module: 'publish', phase: 'prepare', direction: 'request',
    deadlineEpochMilliseconds: 9007199254740991, cancellationID: 'cancel-1', capabilityReferences: [],
    payload: { snapshot: { handle: 'snapshot-1', digest: 'digest-1', revision: '1' },
      targetID: 'target-1', mappingVersion: '1',
      remotePrecondition: { kind: 'version', version: 'v1' }, resourcePolicy: 'none', resources: [],
      destinations: [{ origin: 'https://example.test', purpose: 'content' }] },
  };
  let target = { version: 'v1', digest: 'old', content: 'old content' }, writes = 0, recorded, lookups = 0;
  const contents = new Map([['snapshot-1','fixed content']]);
  const ops = {
    async readContent(handle) { if (!contents.has(handle)) throw new Error('Unexpected content handle'); return contents.get(handle); },
    async readTarget() {
      const snapshot = { handle: `remote-${target.version}`, digest: target.digest, revision: target.version };
      contents.set(snapshot.handle,target.content);
      return { version:target.version, digest:target.digest, snapshot };
    },
    async conditionalWrite(input) {
      if (input.content !== 'fixed content' || input.precondition.version !== 'v1') throw new Error('Unexpected write');
      writes++;
      target = { version: 'v2', digest: 'digest-1', content: input.content };
      recorded = { status: 'confirmed', operationID: input.operationID, remoteID: 'target-1', writtenVersion: 'v2', reconciliation: { operationID: input.operationID, token: 'token' } };
      return { status: 'unknown', operationID: input.operationID, reconciliation: recorded.reconciliation };
    },
    async lookupOperation(operationID, ...tokens) {
      if (operationID !== request.operationID || tokens.length) throw new Error('Unexpected original-operation lookup');
      lookups++; return recorded;
    },
    async reconcile(operationID, token) {
      if (operationID !== request.operationID || token !== 'token') throw new Error('Unexpected reconciliation');
      return recorded;
    },
  };
  const publish = integration.modules.publish;
  const prepared = await publish.prepare(request, ops);
  const preparedWrites = writes;
  if (prepared.status !== 'plan') throw new Error('Expected plan');
  const receipt = await publish.apply({ ...request, phase: 'apply', payload: { plan: prepared.plan, reviewGrantID: 'grant' } }, ops);
  const verifyRequest = { ...request, phase: 'verify', payload: { plan: prepared.plan, receipt, localSave: 'saved' } };
  const verified = await publish.verify(verifyRequest, ops);
  const recovered = await publish.verify({ ...verifyRequest, payload: { plan: prepared.plan, localSave:'saved' } },ops);
  const readbackContent = await ops.readContent(verified.remoteSnapshot.handle);
  target = { version: 'v3', digest: 'later-edit', content: 'later content' };
  const later = await publish.verify(verifyRequest, ops);
  return JSON.stringify({ capabilities: integration.capabilities, integrationID: integration.declaration.id,
    stages: Object.keys(publish), frozen: Object.isFrozen(publish),
    buffer: typeof Buffer, url: typeof URL, process: typeof process,
    prepared: prepared.status, preparedWrites, receipt: receipt.status,
    originalOperation: verified.originalOperation, currentTarget: verified.currentTarget,
    remoteHandle: verified.remoteSnapshot.handle, readbackContent,
    lostReceiptOriginal: recovered.originalOperation, lostReceiptCurrent: recovered.currentTarget, lostReceiptLookups: lookups,
    laterOriginal: later.originalOperation, laterCurrent: later.currentTarget, writes });
}
