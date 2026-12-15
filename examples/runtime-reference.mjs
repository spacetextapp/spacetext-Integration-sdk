import { encodeUTF8, decodeUTF8, encodeBase64, decodeBase64 } from '../dist/host-services.js';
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
  let uploads = new Map(), next = 0;
  function reference(content, revision = '1') {
    const handle = `temporary-${next++}`;
    contents.set(handle,content);
    return { handle,digest:'temporary',revision };
  }
  const ops = { async request(frame) {
    const ok = fields => ({ status:'ok',service:frame.service,...fields });
    if (frame.service === 'checkCancelled') return ok({});
    if (frame.service === 'content.readRange') {
      const bytes = encodeUTF8(contents.get(frame.reference.handle));
      return ok({ bytes:encodeBase64(bytes.subarray(frame.offset,frame.offset+frame.length)),totalBytes:bytes.length });
    }
    if (frame.service === 'content.begin') { const uploadID = `upload-${next++}`; uploads.set(uploadID,{ revision:frame.revision,parts:[],length:frame.length }); return ok({ uploadID }); }
    if (frame.service === 'content.append') { uploads.get(frame.uploadID).parts.push(...decodeBase64(frame.bytes)); return ok({}); }
    if (frame.service === 'content.commit') {
      const upload = uploads.get(frame.uploadID);
      if (upload.parts.length !== upload.length) throw new Error('Incomplete upload');
      const handle = `remote-${upload.revision}`;
      contents.set(handle,decodeUTF8(new Uint8Array(upload.parts)));
      uploads.delete(frame.uploadID);
      return ok({ reference:{ handle,digest:target.digest,revision:upload.revision } });
    }
    if (frame.service !== 'http') throw new Error('Unknown service');
    let value;
    if (frame.url.endsWith('/operation')) {
      const headers = Object.fromEntries(frame.headers.map(h => [h.name,h.value]));
      if (headers['X-Operation-ID'] !== request.operationID) throw new Error('Unexpected operation');
      if (!headers['X-Reconciliation-Token']) lookups++;
      value = recorded;
    } else if (frame.method === 'GET') value = target;
    else {
      const content = contents.get(frame.body.handle);
      const headers = Object.fromEntries(frame.headers.map(h => [h.name,h.value]));
      if (content !== 'fixed content' || headers['If-Match'] !== 'v1') throw new Error('Unexpected write');
      writes++;
      target = { version:'v2',digest:'digest-1',content };
      recorded = { status:'confirmed',operationID:request.operationID,remoteID:'target-1',writtenVersion:'v2',reconciliation:{ operationID:request.operationID,token:'token' } };
      value = { status:'unknown',operationID:request.operationID,reconciliation:recorded.reconciliation };
    }
    return ok({ result:'response',sendState:'possiblySent',httpStatus:200,headers:[],body:reference(JSON.stringify(value)) });
  } };
  const publish = integration.modules.publish;
  const prepared = await publish.prepare(request, ops);
  const preparedWrites = writes;
  if (prepared.status !== 'plan') throw new Error('Expected plan');
  const receipt = await publish.apply({ ...request, phase: 'apply', payload: { plan: prepared.plan, reviewGrantID: 'grant' } }, ops);
  const verifyRequest = { ...request, phase: 'verify', payload: { plan: prepared.plan, receipt, localSave: 'saved' } };
  const verified = await publish.verify(verifyRequest, ops);
  const recovered = await publish.verify({ ...verifyRequest, payload: { plan: prepared.plan, localSave:'saved' } },ops);
  const readbackContent = contents.get(verified.remoteSnapshot.handle);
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
