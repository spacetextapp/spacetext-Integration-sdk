import { feishuProviders } from './providers.js';
import {
  defineIntegration,
  createSyncPlanProposal,
  createSyncChildReceipt,
  createSyncVerifyResult
} from '@spacetext/integration-sdk';

const origin = 'https://open.feishu.cn';

function parameterDigest(input: string): string {
  const seeds = [0x811c9dc5, 0x01000193, 0x27d4eb2f, 0x165667b1, 0x9e3779b9, 0x85ebca6b, 0xc2b2ae35, 0x27d4eb2e];
  return seeds.map(seed => {
    let hash = seed;
    for (const character of input) hash = ((hash ^ character.codePointAt(0)!) * 16777619) >>> 0;
    return hash.toString(16).padStart(8, '0');
  }).join('');
}

async function jsonBody(ops: any, reference: any): Promise<Record<string, unknown>> {
  const text = await ops.content.readText(reference);
  return JSON.parse(text) as Record<string, unknown>;
}

function remoteIdentity(payload: Record<string, unknown>): { id?: string; version?: string } {
  const data = payload.data as Record<string, unknown> | undefined;
  const document = data?.document as Record<string, unknown> | undefined;
  const id = document?.document_id ?? data?.document_id ?? payload.document_id;
  const version = document?.revision_id ?? data?.revision_id ?? payload.revision_id;
  return {
    ...(typeof id === 'string' ? { id } : {}),
    ...(typeof version === 'string' ? { version } : {})
  };
}

export default defineIntegration({
  declaration: {
    id: 'feishu.docs',
    mappingVersion: 'feishu-docs-1',
    contentTypes: ['text/plain'],
    authentication: 'host-account',
    networkOrigins: ['https://open.feishu.cn'],
    configuration: {
      fields: [{ id: 'target', role: 'location', label: 'Existing Feishu document', required: true, kind: 'location' }],
    },
    account: {
      methods: [{
        id: 'feishu-oauth',
        kind: 'host-platform',
        label: 'Feishu account',
        scopes: ['docx:document:create', 'docx:document:write_only', 'docx:document:readonly', 'drive:drive.metadata:readonly'],
        provider: 'feishu',
        flow: 'device-registration'
      }]
    }
  },
  providers: {
    configuration: {
      async validate(request: any, ops: any) { return feishuProviders.configuration.validate(request, ops); }
    },
    locations: {
      async query(request: any, ops: any) { return feishuProviders.locations.query(request, ops); }
    },
    remote: {
      async read(request: any, ops: any) { return feishuProviders.remote.read(request, ops); }
    }
  },
  modules: {
    sync: {
      async prepare(request, ops) {
        await ops.checkCancelled();
        if (request.payload.kind === 'analyze') {
          const input = request.payload.input;
          return {
            kind: 'comparison',
            analysisID: request.payload.analysisID,
            analysisGeneration: request.payload.analysisGeneration,
            inputDigest: request.payload.inputDigest,
            representations: input,
            mapping: { kind: 'identity' }
          };
        }

        const resolution = request.payload.resolution;
        const context = request.payload.planContext;
        const hasRemoteEffect = resolution.effect === 'remote' || resolution.effect === 'both';
        const precondition = context.remotePrecondition;
        const child = {
          slotID: 'feishu-document',
          kind: precondition.kind === 'absent' ? 'create-document' as const : 'update-document' as const,
          target: { kind: 'fixed' as const, id: context.targetID },
          sources: [resolution.content],
          body: { kind: 'fixed' as const, content: resolution.content },
          method: precondition.kind === 'absent' ? 'POST' as const : 'PATCH' as const,
          origin,
          precondition: precondition.kind === 'absent'
            ? { kind: 'absent' as const }
            : { kind: 'version' as const, version: { kind: 'fixed' as const, value: precondition.version } },
          parameterDigest: parameterDigest(JSON.stringify([
            context.targetID,
            precondition.kind,
            precondition.kind === 'version' ? precondition.version : null,
            resolution.content.digest
          ]))
        };
        return {
          status: 'plan' as const,
          plan: createSyncPlanProposal(request, {
            localCandidate: resolution.content,
            preparedContent: resolution.content,
            summary: 'Synchronize the approved text snapshot with the Feishu document.',
            losses: ['Feishu document styles and non-text blocks are not mapped in this preview.'],
            ...(hasRemoteEffect ? { children: [child] } : {})
          })
        };
      },
      async apply(request, ops) {
        await ops.checkCancelled();
        const child = request.payload.child;
        const documentID = encodeURIComponent(child.target.id);
        const url = child.kind === 'create-document'
          ? `${origin}/open-apis/docx/v1/documents`
          : `${origin}/open-apis/docx/v1/documents/${documentID}/blocks/${documentID}`;
        const result = await ops.http({
          childID: child.childID,
          url,
          method: child.method,
          ...(child.precondition.kind === 'version' ? { headers: { 'If-Match': child.precondition.version.value } } : {}),
          ...(child.body.kind === 'fixed' ? { body: child.body.content } : {})
        });

        if (result.result === 'response' && (result.httpStatus === undefined || result.httpStatus < 400) && result.body) {
          const payload = await jsonBody(ops, result.body);
          const identity = remoteIdentity(payload);
          if (result.writeBinding && identity.id && identity.version) {
            return createSyncChildReceipt(request, result, {
              fact: 'confirmed',
              remoteID: identity.id,
              writtenVersion: identity.version
            });
          }
          if (!result.writeBinding) throw new Error('The host did not claim the Feishu write');
          return createSyncChildReceipt(request, result, { fact: 'unknown' });
        }
        if (result.sendState === 'possiblySent') {
          if (!result.writeBinding) throw new Error('A possibly sent Feishu write was not claimed by the host');
          return createSyncChildReceipt(request, result, { fact: 'unknown' });
        }
        return createSyncChildReceipt(request, result, {
          fact: 'not-written',
          reason: result.result === 'response' ? 'Feishu rejected the write' : `Feishu write did not start: ${result.result}`
        });
      },
      async verify(request, ops) {
        await ops.checkCancelled();
        const documentID = encodeURIComponent(request.payload.plan.targetID);
        const result = await ops.http({
          url: `${origin}/open-apis/docx/v1/documents/${documentID}`,
          method: 'GET'
        });
        const identity = result.body && result.result === 'response'
          ? remoteIdentity(await jsonBody(ops, result.body))
          : {};
        const currentTarget = result.result !== 'response'
          ? 'unknown' as const
          : result.httpStatus === 404
            ? 'missing' as const
            : result.body?.digest === request.payload.plan.preparedContent.digest
              ? 'matches-plan' as const
              : 'changed' as const;
        return createSyncVerifyResult(request, {
          childFacts: request.payload.childFacts,
          currentTarget,
          remoteID: request.payload.plan.targetID,
          ...(identity.version === undefined ? {} : { observedVersion: identity.version })
        });
      }
    }
  }
});
