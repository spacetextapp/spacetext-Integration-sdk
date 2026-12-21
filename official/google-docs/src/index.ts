import { docsProviders } from './providers.js';
import { defineIntegration } from '@spacetext/integration-sdk';

const apiOrigin = 'https://docs.googleapis.com';

type JSON = Record<string, unknown>;

type DocumentRead =
  | { kind: 'document'; value: JSON }
  | { kind: 'unavailable'; status?: number; result: string };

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

function object(value: unknown): JSON {
  return value && typeof value === 'object' && !Array.isArray(value) ? value as JSON : {};
}

function revisionID(value: JSON): string | undefined {
  const revision = value.revisionId;
  return typeof revision === 'string' && revision ? revision : undefined;
}

async function readDocument(ops: any, documentID: string): Promise<DocumentRead> {
  await ops.checkCancelled();
  const result = await ops.http({
    url: `${apiOrigin}/v1/documents/${encodeURIComponent(documentID)}`,
    method: 'GET'
  });
  if (result.result !== 'response') {
    return { kind: 'unavailable', result: result.result };
  }
  const status = result.httpStatus;
  if (status === undefined || status >= 400 || !result.body) {
    return { kind: 'unavailable', status, result: 'response' };
  }
  return { kind: 'document', value: object(await jsonBody(ops, result.body)) };
}

function deletableDocumentLength(text: string): number {
  // The Docs API rejects deleting the required trailing newline of a segment.
  return text.endsWith('\n') ? text.length - 1 : text.length;
}

function documentText(value: JSON): string {
  let output = '';
  function visit(input: unknown): void {
    if (!input) return;
    if (Array.isArray(input)) {
      input.forEach(visit);
      return;
    }
    const item = object(input);
    const textRun = object(item.textRun);
    if (typeof textRun.content === 'string') output += textRun.content;
    ['content', 'elements', 'paragraph', 'sectionBreak', 'table', 'tableRow', 'tableCell'].forEach(
      name => visit(item[name])
    );
  }
  visit(value.body);
  return output;
}

async function replaceDocumentText(
  ops: any,
  documentID: string,
  current: JSON,
  text: string
): Promise<{ kind: 'no-change'; revision?: string } | { kind: 'written'; result: any }> {
  const revision = revisionID(current);
  const requests: Array<Record<string, unknown>> = [];
  const existingLength = deletableDocumentLength(documentText(current));
  if (existingLength > 0) {
    requests.push({
      deleteContentRange: { range: { startIndex: 1, endIndex: 1 + existingLength } }
    });
  }
  if (text.length > 0) {
    requests.push({ insertText: { location: { index: 1 }, text } });
  }
  if (!requests.length) return { kind: 'no-change', revision };

  const body = await ops.content.save(
    JSON.stringify({
      requests,
      ...(revision ? { writeControl: { requiredRevisionId: revision } } : {})
    }),
    revision ?? 'conditional'
  );
  const result = await ops.http({
    url: `${apiOrigin}/v1/documents/${encodeURIComponent(documentID)}:batchUpdate`,
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body
  });
  return { kind: 'written', result };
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
        const text = await ops.content.readText(plan.preparedContent);
        const current = await readDocument(ops, plan.targetID);
        if (current.kind !== 'document') {
          return {
            status: 'not-written' as const,
            operationID: request.operationID,
            reason: current.kind === 'unavailable' && current.status === 404
              ? 'The selected Google Doc no longer exists'
              : 'Google could not be read before the write'
          };
        }

        const write = await replaceDocumentText(ops, plan.targetID, current.value, text);
        if (write.kind === 'no-change') {
          return {
            status: 'confirmed' as const,
            operationID: request.operationID,
            remoteID: plan.targetID,
            writtenVersion: write.revision ?? 'unchanged',
            reconciliation: { operationID: request.operationID, token: plan.targetID }
          };
        }
        const result = write.result;

        // The host marks possiblySent as soon as a socket opens, including calls that later
        // return a complete HTTP response. A finished response is the authority; possiblySent
        // only covers timeouts and transport loss after the request may have left the machine.
        if (result.result === 'response') {
          if ((result.httpStatus === undefined || result.httpStatus < 400) && result.body) {
            await jsonBody(ops, result.body);
            const updated = await readDocument(ops, plan.targetID);
            const identity = updated.kind === 'document'
              ? documentIdentity({ documentId: plan.targetID, revisionId: revisionID(updated.value) })
              : {};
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
            reason: 'Google Docs rejected the write'
          };
        }
        if (result.sendState === 'possiblySent') {
          return {
            status: 'unknown' as const,
            operationID: request.operationID,
            reconciliation: { operationID: request.operationID, token: request.operationID }
          };
        }
        return {
          status: 'not-written' as const,
          operationID: request.operationID,
          reason: `Google Docs write did not start: ${result.result}`
        };
      },
      async verify(request, ops) {
        await ops.checkCancelled();
        const plan = request.payload.plan;
        const result = await readDocument(ops, plan.targetID);
        const currentTarget = result.kind === 'unavailable' && result.status === 404
          ? 'missing' as const
          : result.kind !== 'document'
            ? 'unknown' as const
            : documentText(result.value) === await ops.content.readText(plan.preparedContent)
              ? 'matches-plan' as const
              : 'changed' as const;
        const revision = result.kind === 'document' ? revisionID(result.value) : undefined;
        const identity = documentIdentity({ documentId: plan.targetID, revisionId: revision });
        const snapshot = currentTarget !== 'missing' && currentTarget !== 'unknown' && revision
          ? await ops.content.save(
            JSON.stringify({ id: identity.id, version: revision }),
            revision,
            { source: plan.preparedContent }
          )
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
