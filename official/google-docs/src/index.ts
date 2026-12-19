import { docsProviders } from './providers.js';
import { defineIntegration } from '@spacetext/integration-sdk';

const apiOrigin = 'https://docs.googleapis.com';

async function jsonBody(ops: any, reference: any): Promise<Record<string, unknown>> {
  const text = await ops.content.readText(reference);
  return JSON.parse(text) as Record<string, unknown>;
}

function documentIdentity(payload: Record<string, unknown>): { id?: string; version?: string } {
  const id = payload.documentId;
  const version = payload.revisionId;
  return {
    ...(typeof id === 'string' ? { id } : {}),
    ...(typeof version === 'string' ? { version } : {})
  };
}

export default defineIntegration({
  declaration: {
    id: 'google.docs',
    mappingVersion: 'google-docs-publish-1',
    contentTypes: ['text/plain'],
    authentication: 'host-account',
    networkOrigins: ['https://docs.googleapis.com', 'https://www.googleapis.com'],
    configuration: {
      fields: [{ id: 'target', role: 'location', label: 'Existing Google Doc', required: true, kind: 'location' }]
    },
    account: {
      methods: [{
        id: 'google-oauth',
        kind: 'host-platform',
        label: 'Google account',
        provider: 'google',
        flow: 'browser-pkce',
        scopes: ['https://www.googleapis.com/auth/documents', 'https://www.googleapis.com/auth/drive.file']
      }]
    }
  },
  providers: {
    configuration: {
      async validate(request: any, ops: any) { return docsProviders.configuration.validate(request, ops); }
    },
    locations: {
      async query(request: any, ops: any) { return docsProviders.locations.query(request, ops); }
    },
    remote: {
      async read(request: any, ops: any) { return docsProviders.remote.read(request, ops); }
    }
  },
  modules: {
    publish: {
      async prepare(request, ops) {
        await ops.checkCancelled();
        const input = request.payload;
        return {
          status: 'plan' as const,
          plan: {
            planID: `${request.operationID}:plan`,
            operationID: request.operationID,
            integrationID: request.integrationID,
            packageVersion: request.packageVersion,
            snapshot: input.snapshot,
            ...(input.accountID === undefined ? {} : { accountID: input.accountID }),
            targetID: input.targetID,
            mappingVersion: input.mappingVersion,
            remotePrecondition: input.remotePrecondition,
            resourcePolicy: input.resourcePolicy,
            resources: [...input.resources],
            destinations: [...input.destinations],
            summary: 'Publish the approved text snapshot as one Google Docs document.',
            losses: ['Rich Space formatting is not mapped in this one-way preview.'],
            preparedContent: input.snapshot
          }
        };
      },
      async apply(request, ops) {
        await ops.checkCancelled();
        const plan = request.payload.plan;
        const documentID = encodeURIComponent(plan.targetID);
        const result = await ops.http({
          url: plan.remotePrecondition.kind === 'absent'
            ? `${apiOrigin}/v1/documents`
            : `${apiOrigin}/v1/documents/${documentID}`,
          method: plan.remotePrecondition.kind === 'absent' ? 'POST' : 'PATCH',
          ...(plan.remotePrecondition.kind === 'version'
            ? { headers: { 'If-Match': plan.remotePrecondition.version } }
            : {}),
          body: plan.preparedContent
        });

        if (result.sendState === 'possiblySent') {
          return {
            status: 'unknown' as const,
            operationID: request.operationID,
            reconciliation: { operationID: request.operationID, token: request.operationID }
          };
        }
        if (result.result === 'response' && (result.httpStatus === undefined || result.httpStatus < 400) && result.body) {
          const identity = documentIdentity(await jsonBody(ops, result.body));
          if (identity.id && identity.version) {
            return {
              status: 'confirmed' as const,
              operationID: request.operationID,
              remoteID: identity.id,
              writtenVersion: identity.version,
              reconciliation: { operationID: request.operationID, token: identity.id }
            };
          }
          return {
            status: 'unknown' as const,
            operationID: request.operationID,
            reconciliation: { operationID: request.operationID, token: request.operationID }
          };
        }
        return {
          status: 'not-written' as const,
          operationID: request.operationID,
          reason: result.result === 'response' ? 'Google Docs rejected the write' : `Google Docs write did not start: ${result.result}`
        };
      },
      async verify(request, ops) {
        await ops.checkCancelled();
        const documentID = encodeURIComponent(request.payload.plan.targetID);
        const result = await ops.http({
          url: `${apiOrigin}/v1/documents/${documentID}`,
          method: 'GET'
        });
        const identity = result.body && result.result === 'response'
          ? documentIdentity(await jsonBody(ops, result.body))
          : {};
        const currentTarget = result.result !== 'response'
          ? 'unknown' as const
          : result.httpStatus === 404
            ? 'missing' as const
            : result.body?.digest === request.payload.plan.preparedContent.digest
              ? 'matches-plan' as const
              : 'changed' as const;
        const snapshot = result.body && currentTarget !== 'missing' && currentTarget !== 'unknown'
          ? await ops.content.save(JSON.stringify(identity), identity.version ?? 'unknown', { source: result.body })
          : undefined;
        return {
          originalOperation: request.payload.receipt?.status ?? 'unknown',
          currentTarget,
          remoteID: request.payload.plan.targetID,
          ...(identity.version === undefined ? {} : { observedVersion: identity.version }),
          ...(snapshot === undefined ? {} : { remoteSnapshot: snapshot })
        };
      }
    }
  }
});
