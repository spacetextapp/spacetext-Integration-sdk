import type {
  ConfigurationValidationRequest,
  ConfigurationValidationResult,
  HostServices,
  LocationsQueryRequest,
  LocationsQueryResult,
  RemoteReadRequest,
  RemoteReadResult,
} from '@spacetext/integration-sdk';

const origin = 'https://www.googleapis.com';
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

async function requestJSON(ops: HostServices, url: string): Promise<JSON | Unavailable> {
  await ops.checkCancelled();
  const response = await ops.http({ url, method: 'GET' });
  if (response.result !== 'response') return cancelled(response.result);
  if (response.httpStatus !== undefined && response.httpStatus >= 400) return unavailable(response.httpStatus);
  if (!response.body) return { status: 'unavailable', reason: 'unsupported' };
  const value: unknown = JSON.parse(await ops.content.readText(response.body));
  return value && typeof value === 'object' && !Array.isArray(value) ? value as JSON : { status: 'unavailable', reason: 'unsupported' };
}

async function requestText(ops: HostServices, url: string): Promise<string | Unavailable> {
  await ops.checkCancelled();
  const response = await ops.http({ url, method: 'GET' });
  if (response.result !== 'response') return cancelled(response.result);
  if (response.httpStatus !== undefined && response.httpStatus >= 400) return unavailable(response.httpStatus);
  if (!response.body) return { status: 'unavailable', reason: 'unsupported' };
  return await ops.content.readText(response.body);
}

function query(base: string, parameters: Record<string, string>): string {
  const suffix = Object.entries(parameters)
    .filter(([, value]) => value.length > 0)
    .map(([key, value]) => `${encodeURIComponent(key)}=${encodeURIComponent(value)}`)
    .join('&');
  return suffix ? `${base}?${suffix}` : base;
}

function item(value: unknown): any | undefined {
  const input = value && typeof value === 'object' && !Array.isArray(value) ? value as JSON : undefined;
  const id = typeof input?.id === 'string' ? input.id : '';
  const name = typeof input?.name === 'string' ? input.name : '';
  const mimeType = typeof input?.mimeType === 'string' ? input.mimeType : '';
  return id && name ? { id, name, description: mimeType, expandable: false, selectable: true } : undefined;
}

async function listFiles(request: LocationsQueryRequest, ops: HostServices, mimeTypes: readonly string[]): Promise<LocationsQueryResult> {
  const search = typeof request.payload.search === 'string' ? request.payload.search : '';
  const conditions = ['trashed=false'];
  if (mimeTypes.length) conditions.push(`(${mimeTypes.map(type => `mimeType='${type.replaceAll("'", "\\'")}'`).join(' or ')})`);
  if (search) conditions.push(`name contains '${search.replaceAll("'", "\\'")}'`);
  const result = await requestJSON(ops, query(`${origin}/drive/v3/files`, {
    pageSize: '25',
    orderBy: 'modifiedByMeTime desc',
    fields: 'nextPageToken,files(id,name,mimeType,headRevisionId)',
    q: conditions.join(' and '),
    ...(request.payload.cursor ? { pageToken: String(request.payload.cursor) } : {}),
  }));
  if ((result as {status?: unknown}).status === 'unavailable') throw new Error((result as Unavailable).reason);
  const payload = result as JSON;
  const files = Array.isArray(payload.files) ? payload.files : [];
  const nextPageToken = typeof payload.nextPageToken === 'string' ? payload.nextPageToken : '';
  return {
    items: files.map(item).filter((value): value is any => value !== undefined),
    ...(nextPageToken ? { nextCursor: nextPageToken } : {}),
  };
}

async function readFile(request: RemoteReadRequest, ops: HostServices, mediaURL: string): Promise<RemoteReadResult> {
  const targetID = request.payload.targetID;
  const metadata = await requestJSON(ops, query(`${origin}/drive/v3/files/${encodeURIComponent(targetID)}`, {
    fields: 'id,headRevisionId,revisionId',
  }));
  if ((metadata as {status?: unknown}).status === 'unavailable') return metadata as Unavailable;
  const document = metadata as JSON;
  const revision = typeof document.headRevisionId === 'string'
    ? document.headRevisionId
    : typeof document.revisionId === 'string' ? document.revisionId : undefined;
  if (!revision || document.id !== targetID) return { status: 'unavailable', reason: 'unsupported' };
  if (request.payload.expectedRevision !== undefined && request.payload.expectedRevision !== revision) {
    return { status: 'unavailable', reason: 'changed' };
  }
  const text = await requestText(ops, mediaURL);
  if (typeof text !== 'string') return text;
  return { status: 'snapshot', remoteID: targetID, revision, content: await ops.content.save(text, revision) };
}

function selectedTarget(request: ConfigurationValidationRequest): string {
  const value = request.payload.values.find(item => item.fieldID === fieldID);
  return typeof value?.value === 'string' ? value.value : '';
}

function validationError(reason: string, platform: string): ConfigurationValidationResult['errors'][number] {
  if (reason === 'not-found') {
    return { fieldID, code: 'invalid', message: `The selected ${platform} no longer exists. Choose it again from Locations.` };
  }
  if (reason === 'permission-denied') {
    return { fieldID, code: 'permission-denied', message: `Space does not have permission to read the selected ${platform}. Grant access to this file.` };
  }
  if (reason === 'authentication-required') {
    return { fieldID, code: 'unavailable', message: `Google sign-in is required to verify the selected ${platform}.` };
  }
  return { fieldID, code: 'unavailable', message: `Google could not verify the selected ${platform}. Try again.` };
}

async function verifyGoogleFile(request: ConfigurationValidationRequest, ops: HostServices, platform: string): Promise<ConfigurationValidationResult> {
  const targetID = selectedTarget(request);
  if (!targetID) return { errors: [{ fieldID, code: 'required', message: `Choose an existing ${platform}.` }] };
  const metadata = await requestJSON(ops, query(`${origin}/drive/v3/files/${encodeURIComponent(targetID)}`, {
    fields: 'id',
  }));
  if ((metadata as { status?: unknown }).status === 'unavailable') {
    return { errors: [validationError((metadata as Unavailable).reason, platform)] };
  }
  if ((metadata as JSON).id !== targetID) {
    return { errors: [validationError('not-found', platform)] };
  }
  return { errors: [] };
}

export const driveProviders = {
  configuration: {
    async validate(request: ConfigurationValidationRequest, ops: HostServices): Promise<ConfigurationValidationResult> {
      return await verifyGoogleFile(request, ops, 'Google Drive file');
    },
  },
  locations: {
    async query(request: LocationsQueryRequest, ops: HostServices): Promise<LocationsQueryResult> {
      return await listFiles(request, ops, []);
    },
  },
  remote: {
    async read(request: RemoteReadRequest, ops: HostServices): Promise<RemoteReadResult> {
      return await readFile(request, ops, query(`${origin}/drive/v3/files/${encodeURIComponent(request.payload.targetID)}`, { alt: 'media' }));
    },
  },
};
