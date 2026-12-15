import {
  createSyncChildReceipt,
  createSyncPlanProposal,
  createSyncVerifyResult,
  defineIntegration,
  type SyncModule,
  type WriteModule
} from '@spacetext/integration-sdk';
const module: WriteModule<{}> = {
  async prepare() { return { status: 'no-change', reason: 'equal' }; },
  async apply() { return { status: 'not-written', operationID: '1', reason: 'conflict' }; },
  async verify() { return { originalOperation: 'not-written', currentTarget: 'unknown' }; },
};
const declaration = { id: 'consumer', packageVersion: '1', mappingVersion: '1', hostAPIVersion: '1' as const, contentTypes: ['text/plain'], authentication: 'none' as const, networkOrigins: [] };
const integration = defineIntegration({ declaration, modules: { publish: module } });
if (!Object.isFrozen(integration.modules.publish) || typeof integration.modules.publish?.prepare !== 'function') throw new Error('Lost captured module');
let rejected = false;
try { defineIntegration({ declaration, modules: { publish: Object.create(module) } }); } catch { rejected = true; }
if (!rejected) throw new Error('Inherited methods accepted');

const withRead = defineIntegration({ declaration, modules: { publish: module }, providers: { remote: { async read(request, services) { await services.checkCancelled(); return { status:'unavailable',reason:'not-found' }; } } } });
if (withRead.providerCapabilities?.[0] !== 'remote.read' || withRead.capabilities.includes('sync')) throw new Error('Read changed write capabilities');

const syncModule: SyncModule<{}> = {
  async prepare(request) {
    if (request.payload.kind === 'analyze') {
      return {
        kind: 'comparison',
        analysisID: request.payload.analysisID,
        analysisGeneration: request.payload.analysisGeneration,
        inputDigest: request.payload.inputDigest,
        representations: request.payload.input,
        mapping: { kind: 'identity' }
      };
    }
    const content = request.payload.resolution.content;
    return {
      status: 'plan',
      plan: createSyncPlanProposal(request, {
        localCandidate: content,
        preparedContent: content,
        summary: 'Synchronize file'
      })
    };
  },
  async apply(request) {
    return createSyncChildReceipt(request, {}, {
      fact: 'not-written',
      reason: 'Sync adapter is not configured'
    });
  },
  async verify(request) {
    return createSyncVerifyResult(request, {
      childFacts: [],
      currentTarget: 'unknown'
    });
  }
};
const syncIntegration = defineIntegration({ declaration, modules: { sync: syncModule } });
if (syncIntegration.capabilities[0] !== 'sync' || typeof syncIntegration.modules.sync?.verify !== 'function') throw new Error('Lost captured sync module');
