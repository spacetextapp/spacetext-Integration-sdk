import { defineIntegration } from '../dist/index.js';

export const integration = defineIntegration({
  declaration: {
    id: 'example.platform', packageVersion: '0.0.0-preview.1', mappingVersion: '1',
    hostAPIVersion: '1', contentTypes: ['text/plain'], authentication: 'none',
    networkOrigins: ['https://example.test'],
  },
  modules: {
    publish: {
      async prepare(request, ops) {
        const input = request.payload;
        const response = await ops.http({ url:'https://example.test/target', method:'GET' });
        if (response.result !== 'response' || !response.body) throw new Error('Target unavailable');
        const current = JSON.parse(await ops.content.readText(response.body));
        if (current?.digest === input.snapshot.digest) return { status: 'no-change', reason: 'Content matches' };
        if (input.remotePrecondition.kind === 'version' && current?.version !== input.remotePrecondition.version) return { status: 'blocked', code: 'conflict', reason: 'Target changed' };
        if (input.remotePrecondition.kind === 'absent' && current) return { status: 'blocked', code: 'conflict', reason: 'Target exists' };
        return { status: 'plan', plan: {
          ...input, planID: `${request.operationID}:plan`, operationID: request.operationID,
          integrationID: request.integrationID, packageVersion: request.packageVersion, preparedContent: input.snapshot,
          summary: 'Write the fixed snapshot to the selected target', losses: [],
        } };
      },
      async apply(request, ops) {
        const plan = request.payload.plan;
        const response = await ops.http({ url:'https://example.test/target', method:'PUT', headers:{ 'If-Match':plan.remotePrecondition.version ?? '*', 'X-Operation-ID':request.operationID }, body:plan.preparedContent });
        if (response.result !== 'response' || !response.body) return { status:'unknown', operationID:request.operationID, reconciliation:{ operationID:request.operationID, token:request.operationID } };
        return JSON.parse(await ops.content.readText(response.body));
      },
      async verify(request, ops) {
        const { plan, receipt } = request.payload;
        if (plan.operationID !== request.operationID || (receipt && receipt.operationID !== request.operationID) || (receipt && 'reconciliation' in receipt && receipt.reconciliation.operationID !== request.operationID)) throw new Error('Operation identity mismatch');
        const lookup = await ops.http({ url:'https://example.test/operation', method:'GET', headers:{ 'X-Operation-ID':request.operationID, ...(receipt && 'reconciliation' in receipt ? { 'X-Reconciliation-Token':receipt.reconciliation.token } : {}) } });
        const original = lookup.result === 'response' && lookup.body ? JSON.parse(await ops.content.readText(lookup.body)) : undefined;
        if (original && original.operationID !== request.operationID) throw new Error('Reconciled operation identity mismatch');
        const fetched = await ops.http({ url:'https://example.test/target', method:'GET' });
        const current = fetched.result === 'response' && fetched.body ? JSON.parse(await ops.content.readText(fetched.body)) : undefined;
        const snapshot = current?.content === undefined ? undefined : await ops.content.save(current.content, current.version, { source:fetched.body });
        return {
          originalOperation: original?.status ?? 'unknown',
          currentTarget: !current ? 'missing' : current.digest === plan.preparedContent.digest ? 'matches-plan' : 'changed',
          ...(current ? { remoteID: plan.targetID, observedVersion: current.version, ...(snapshot ? { remoteSnapshot: snapshot } : {}) } : {}),
        };
      },
    },
  },
});
