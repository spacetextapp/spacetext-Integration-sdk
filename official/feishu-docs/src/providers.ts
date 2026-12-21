import type {
  ConfigurationValidationRequest,
  ConfigurationValidationResult,
  HostServices,
  LocationsQueryRequest,
  LocationsQueryResult,
  RemoteReadRequest,
  RemoteReadResult,
} from '@spacetext/integration-sdk';

const origin = 'https://open.feishu.cn';
const fieldID = 'target';

type JSON = Record<string, unknown>;
type Unavailable = { status: 'unavailable'; reason: 'not-found' | 'permission-denied' | 'authentication-required' | 'unsupported' | 'changed' };

function unavailable(status: number | undefined): Unavailable {
  if (status === 401) return { status: 'unavailable', reason: 'authentication-required' };
  if (status === 403) return { status: 'unavailable', reason: 'permission-denied' };
  if (status === 404 || status === 410) return { status: 'unavailable', reason: 'not-found' };
  if (status === 409) return { status: 'unavailable', reason: 'changed' };
  return { status: 'unavailable', reason: 'unsupported' };
}

function cancelled(result: string): Unavailable {
  return result === 'cancelled' ? { status: 'unavailable', reason: 'changed' } : { status: 'unavailable', reason: 'unsupported' };
}

function object(value: unknown): JSON | undefined {
  return value && typeof value === 'object' && !Array.isArray(value) ? value as JSON : undefined;
}

async function requestJSON(ops: HostServices, url: string): Promise<JSON | Unavailable> {
  await ops.checkCancelled();
  const response = await ops.http({ url, method: 'GET' });
  if (response.result !== 'response') return cancelled(response.result);
  if (!response.body) {
    return response.httpStatus !== undefined && response.httpStatus >= 400
      ? unavailable(response.httpStatus)
      : { status: 'unavailable', reason: 'unsupported' };
  }
  const value = object(JSON.parse(await ops.content.readText(response.body)));
  if (!value) return { status: 'unavailable', reason: 'unsupported' };
  if (response.httpStatus !== undefined && response.httpStatus >= 400 && typeof value.code !== 'number') {
    return unavailable(response.httpStatus);
  }
  return value;
}

function query(base: string, parameters: Record<string, string>): string {
  const suffix = Object.entries(parameters)
    .filter(([, value]) => value.length > 0)
    .map(([key, value]) => `${encodeURIComponent(key)}=${encodeURIComponent(value)}`)
    .join('&');
  return suffix ? `${base}?${suffix}` : base;
}

async function readMetadata(ops: HostServices, documentID: string): Promise<JSON | Unavailable> {
  const response = await requestJSON(
    ops,
    `${origin}/open-apis/docx/v1/documents/${encodeURIComponent(documentID)}`,
  );
  if ('status' in response) return response;
  const data = object(response.data);
  const document = object(data?.document);
  return document ?? { status: 'unavailable', reason: 'unsupported' };
}

function item(value: unknown): any | undefined {
  const input = object(value);
  const id = typeof input?.token === 'string' ? input.token : typeof input?.id === 'string' ? input.id : '';
  const name = typeof input?.name === 'string' ? input.name : '';
  const type = typeof input?.type === 'string' ? input.type : '';
  const selectable = ['doc', 'docx'].includes(type);
  return id && name
    ? { id, name, description: type, expandable: false, selectable, ...(selectable ? {} : { unavailableReason: 'Choose a Feishu document.' }) }
    : undefined;
}

function platformFailure(payload: JSON): string | undefined {
  const code = typeof payload.code === 'number' ? payload.code : 0;
  if (code === 0) return undefined;
  if (code === 99991663 || code === 99991661 || code === 99991664) return 'authentication-required';
  return 'permission-denied';
}

async function listDocuments(request: LocationsQueryRequest, ops: HostServices): Promise<LocationsQueryResult> {
  const search = typeof request.payload.search === 'string' ? request.payload.search.trim().toLowerCase() : '';
  // Root listing must not send folder_token=root. This endpoint has no search parameter, so filter the returned page.
  const result = await requestJSON(ops, query(`${origin}/open-apis/drive/v1/files`, {
    page_size: '50',
    order_by: 'EditedTime',
    direction: 'DESC',
    ...(request.payload.cursor ? { page_token: String(request.payload.cursor) } : {}),
  }));
  if ((result as {status?: unknown}).status === 'unavailable') throw new Error((result as Unavailable).reason);
  const payload = result as JSON;
  const failure = platformFailure(payload);
  if (failure) throw new Error(failure);
  const data = object(payload.data);
  const files = Array.isArray(data?.files) ? data.files : [];
  const items = files.map(item).filter((value): value is any => value !== undefined)
    .filter(value => !search || String(value.name).toLowerCase().includes(search));
  return {
    items,
    ...(typeof data?.next_page_token === 'string' && data.next_page_token ? { nextCursor: data.next_page_token } : {}),
  };
}

async function readDocument(request: RemoteReadRequest, ops: HostServices): Promise<RemoteReadResult> {
  const targetID = request.payload.targetID;
  const metadata = await readMetadata(ops, targetID);
  if ((metadata as {status?: unknown}).status === 'unavailable') return metadata as Unavailable;
  const document = metadata as JSON;
  const revision = typeof document.revision_id === 'string' ? document.revision_id : typeof document.revisionId === 'string' ? document.revisionId : undefined;
  if (!revision) return { status: 'unavailable', reason: 'unsupported' };
  if (request.payload.expectedRevision !== undefined && request.payload.expectedRevision !== revision) {
    return { status: 'unavailable', reason: 'changed' };
  }
  const contentResponse = await requestJSON(
    ops,
    `${origin}/open-apis/docx/v1/documents/${encodeURIComponent(targetID)}/raw_content`,
  );
  if ((contentResponse as {status?: unknown}).status === 'unavailable') return contentResponse as Unavailable;
  const payload = contentResponse as JSON;
  const data = object(payload.data);
  if (typeof data?.content !== 'string') return { status: 'unavailable', reason: 'unsupported' };
  return { status: 'snapshot', remoteID: targetID, revision, content: await ops.content.save(data.content, revision) };
}

export const feishuProviders = {
  configuration: {
    async validate(request: ConfigurationValidationRequest, ops: HostServices): Promise<ConfigurationValidationResult> {
      const selected = request.payload.values.some(value => value.fieldID === fieldID && typeof value.value === 'string' && value.value);
      if (!selected) return { errors: [{ fieldID, code: 'required', message: 'Choose an existing Feishu document.' }] };
      const documentID = String(request.payload.values.find(value => value.fieldID === fieldID)?.value);
      const metadata = await readMetadata(ops, documentID);
      if ((metadata as {status?: unknown}).status !== 'unavailable') return { errors: [] };
      const reason = (metadata as Unavailable).reason;
      return {
        errors: [{
          fieldID,
          code: reason === 'authentication-required' || reason === 'permission-denied' ? 'permission-denied' : 'unavailable',
          message: reason === 'not-found' ? 'The selected Feishu document is unavailable.' : 'Could not verify the selected Feishu document.',
        }],
      };
    },
  },
  locations: {
    async query(request: LocationsQueryRequest, ops: HostServices): Promise<LocationsQueryResult> {
      return await listDocuments(request, ops);
    },
  },
  remote: {
    async read(request: RemoteReadRequest, ops: HostServices): Promise<RemoteReadResult> {
      return await readDocument(request, ops);
    },
  },
};
