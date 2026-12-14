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
        const current = await ops.readTarget(input.targetID);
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
        return ops.conditionalWrite({ operationID: request.operationID, targetID: plan.targetID,
          content: await ops.readContent(plan.preparedContent.handle), precondition: plan.remotePrecondition });
      },
      async verify(request, ops) {
        const { plan, receipt } = request.payload;
        if (plan.operationID !== request.operationID || (receipt && receipt.operationID !== request.operationID) || (receipt && 'reconciliation' in receipt && receipt.reconciliation.operationID !== request.operationID)) throw new Error('Operation identity mismatch');
        const original = !receipt ? await ops.lookupOperation(request.operationID) : 'reconciliation' in receipt ? await ops.reconcile(request.operationID, receipt.reconciliation.token) : receipt;
        if (original && original.operationID !== request.operationID) throw new Error('Reconciled operation identity mismatch');
        const current = await ops.readTarget(plan.targetID);
        return {
          originalOperation: original?.status ?? 'unknown',
          currentTarget: !current ? 'missing' : current.digest === plan.preparedContent.digest ? 'matches-plan' : 'changed',
          ...(current ? { remoteID: plan.targetID, observedVersion: current.version, ...(current.snapshot ? { remoteSnapshot: current.snapshot } : {}) } : {}),
        };
      },
    },
  },
});
