import { createHostServices, decodeWireUTF8, validateProtocolValue, type HostServices } from './host-services.js';
import type { ConfigurationDeclaration, AccountDeclaration, ProviderRequest, ProviderResponse, ConfigurationValidationRequest, ConfigurationValidationResult, AccountResolveRequest, AccountResolveResult, LocationsQueryRequest, LocationsQueryResult, RemoteReadRequest, RemoteReadResult, RemoteReadSnapshot, ProviderDeclarations } from './provider-types.generated.js';
export interface IntegrationProviders {
  configuration?: { validate(request: Readonly<ConfigurationValidationRequest>, services: HostServices): Promise<ConfigurationValidationResult> };
  account?: { resolve(request: Readonly<AccountResolveRequest>, services: HostServices): Promise<AccountResolveResult> };
  locations?: { query(request: Readonly<LocationsQueryRequest>, services: HostServices): Promise<LocationsQueryResult> };
  remote?: { read(request: Readonly<RemoteReadRequest>, services: HostServices): Promise<RemoteReadResult> };
}
export type ProviderName = 'configuration.validate' | 'account.resolve' | 'locations.query' | 'remote.read';
const specifications = { configuration:['validate','ConfigurationValidationResult'], account:['resolve','AccountResolveResult'], locations:['query','LocationsQueryResult'], remote:['read','RemoteReadResult'] } as const;
function parse<T>(input: string | Uint8Array, definition: string): T {
  const value: unknown = JSON.parse(decodeWireUTF8(input));
  if (!validateProtocolValue(definition,value)) throw new Error('Invalid provider frame');
  return value as T;
}
export function parseProviderRequest(input: string | Uint8Array): ProviderRequest { return parse(input,'ProviderRequest'); }
export function parseProviderResponse(input: string | Uint8Array): ProviderResponse { return parse(input,'ProviderResponse'); }
export function parseProviderDeclarations(input: string | Uint8Array): ProviderDeclarations {
  const value = parse<ProviderDeclarations>(input,'ProviderDeclarations');
  validateProviderDeclarations(value);
  return value;
}
function httpsEndpoint(endpoint: string, origins: readonly string[]): void {
  const matched = /^(https:\/\/[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?(?::[1-9][0-9]{0,4})?)(\/[^\s?#\\]*)?$/.exec(endpoint);
  if (!matched || matched[0] !== endpoint || !origins.includes(matched[1]!)) throw new Error('Expected a declared HTTPS endpoint without credentials, query or fragment');
}
export function validateProviderDeclarations(declaration: { authentication: string; networkOrigins: readonly string[]; configuration?: ConfigurationDeclaration; account?: AccountDeclaration }): void {
  const context = {authentication:declaration.authentication,networkOrigins:declaration.networkOrigins,...(declaration.configuration !== undefined ? {configuration:declaration.configuration} : {}),...(declaration.account !== undefined ? {account:declaration.account} : {})};
  if (!validateProtocolValue('ProviderDeclarations',context)) throw new Error('Invalid provider declarations');
  for (const origin of declaration.networkOrigins) {
    httpsEndpoint(origin,[origin]);
    if (origin.slice(8).includes('/')) throw new Error('Expected HTTPS origin');
  }
  const configuration = declaration.configuration;
  if (configuration !== undefined) {
    if (!validateProtocolValue('ConfigurationDeclaration',configuration)) throw new Error('Invalid configuration declaration');
    const fields = configuration.fields;
    const ids = new Set(fields.map(field=>field.id));
    if (ids.size !== fields.length) throw new Error('Duplicate field ID');
    const complete = new Set<string>();
    function visit(id: string, active: Set<string>): void {
      if (complete.has(id)) return;
      if (active.has(id) || !ids.has(id)) throw new Error('Invalid field dependencies');
      active.add(id);
      const field = fields.find(field=>field.id === id)!;
      for (const dependency of field.dependsOn ?? []) visit(dependency,active);
      active.delete(id); complete.add(id);
    }
    for (const field of fields) {
      visit(field.id,new Set());
      if (field.kind === 'choice' && (!field.options.length || new Set(field.options.map(option=>option.value)).size !== field.options.length || field.default !== undefined && !field.options.some(option=>option.value === field.default))) throw new Error('Invalid field options');
      if (field.kind === 'url' && field.default !== undefined) httpsEndpoint(field.default,declaration.networkOrigins);
      if (field.role === 'location' && field.kind !== 'location' || field.kind === 'location' && field.role !== 'location' && field.role !== 'extension') throw new Error('Incompatible standard field');
    }
  }
  if (declaration.account !== undefined) {
    if (declaration.authentication !== 'host-account' || !validateProtocolValue('AccountDeclaration',declaration.account)) throw new Error('Invalid account declaration');
    const methods = declaration.account.methods;
    if (!methods.length || new Set(methods.map(method=>method.id)).size !== methods.length) throw new Error('Invalid account methods');
    for (const method of methods) if (method.kind === 'oauth2') {
      for (const endpoint of [method.authorizationEndpoint,method.tokenEndpoint,...(method.refreshEndpoint ? [method.refreshEndpoint] : [])]) httpsEndpoint(endpoint,declaration.networkOrigins);
      if (method.clientConfiguration === 'public-client' && (!method.clientID || method.clientAuthentication !== 'none')) throw new Error('Public client requires public identity without client secret authentication');
      if (new Set(method.scopes).size !== method.scopes.length) throw new Error('Duplicate OAuth scope');
    }
    for (const method of methods) if (method.kind === 'host-platform') {
      const allowedScopes = method.provider === 'google'
        ? ['https://www.googleapis.com/auth/documents', 'https://www.googleapis.com/auth/drive.file']
        : [
          'offline_access', 'docx:document',
          'docx:document:create', 'docx:document:write_only', 'docx:document:readonly',
          'wiki:node:create', 'wiki:node:read', 'wiki:node:retrieve', 'wiki:space:retrieve',
          'drive:drive.metadata:readonly', 'space:document:retrieve', 'docs:document.media:upload',
          'board:whiteboard:node:create', 'space:document:delete',
        ];
      const expectedFlow = method.provider === 'google' ? 'browser-pkce' : 'device-registration';
      if (method.flow !== expectedFlow) throw new Error('Invalid host platform flow');
      if (!method.scopes.length || new Set(method.scopes).size !== method.scopes.length) throw new Error('Invalid host platform scopes');
      if (!method.scopes.every(scope => allowedScopes.includes(scope))) throw new Error('Unknown host platform scope');
    }
  }
}
export function captureProviders(input: IntegrationProviders, declaration: { id: string; packageVersion: string; authentication: string; configuration?: ConfigurationDeclaration; account?: AccountDeclaration }): { providers: Readonly<IntegrationProviders>; providerCapabilities: readonly ProviderName[] } {
  if (!input || ![Object.prototype,null].includes(Object.getPrototypeOf(input))) throw new Error('Invalid providers');
  const captured: Record<string,unknown> = {};
  const capabilities: ProviderName[] = [];
  for (const key of Reflect.ownKeys(input)) {
    if (typeof key !== 'string' || !Object.hasOwn(specifications,key)) throw new Error('Unknown provider');
    const descriptor = Object.getOwnPropertyDescriptor(input,key)!;
    if (!descriptor.enumerable || !('value' in descriptor)) throw new Error('Expected provider data property');
    const provider = descriptor.value;
    const [method,resultDefinition] = specifications[key as keyof typeof specifications];
    if (!provider || ![Object.prototype,null].includes(Object.getPrototypeOf(provider)) || Reflect.ownKeys(provider).length !== 1) throw new Error('Invalid provider');
    const implementation = Object.getOwnPropertyDescriptor(provider,method);
    if (!implementation?.enumerable || !('value' in implementation) || typeof implementation.value !== 'function') throw new Error('Incomplete provider');
    if (key === 'account' && (declaration.authentication !== 'host-account' || !declaration.account)) throw new Error('Account provider requires an account declaration');
    if (key === 'locations' && !declaration.configuration?.fields.some(field=>field.kind === 'location')) throw new Error('Locations provider requires a location field');
    const capability = `${key}.${method}` as ProviderName;
    const invoke = implementation.value as (request: ProviderRequest, services: HostServices)=>Promise<unknown>;
    captured[key] = Object.freeze({[method]:async (input: unknown,bridge: {request(frame: unknown): Promise<unknown>})=>{
      const request = parseProviderRequest(JSON.stringify(input));
      if (request.provider !== capability || request.integrationID !== declaration.id || request.packageVersion !== declaration.packageVersion) throw new Error('Provider identity mismatch');
      if ('accountID' in request.payload && declaration.authentication === 'none' || capability === 'account.resolve' && !declaration.account?.methods.some(method=>method.id === (request.payload as {methodID?: string}).methodID)) throw new Error('Provider account mismatch');
      if (capability === 'locations.query' && !declaration.configuration?.fields.some(field=>field.id === (request.payload as {fieldID?: string}).fieldID && field.kind === 'location')) throw new Error('Provider field mismatch');
      if (declaration.authentication === 'host-account' && ['locations.query','remote.read'].includes(capability) && !('accountID' in request.payload)) throw new Error('Provider requires an account');
      if ('values' in request.payload) {
        const fields = declaration.configuration?.fields ?? [];
        const values = request.payload.values;
        if (new Set(values.map(value=>value.fieldID)).size !== values.length) throw new Error('Duplicate configuration value');
        for (const value of values) {
          const field = fields.find(field=>field.id === value.fieldID);
          if (!field || (field.kind === 'boolean') !== (typeof value.value === 'boolean') || field.kind === 'choice' && !field.options.some(option=>option.value === value.value)) throw new Error('Invalid configuration value');
        }
      }
      const originalTarget = capability === 'remote.read' ? {targetID:(request.payload as RemoteReadRequest['payload']).targetID,expectedRevision:(request.payload as RemoteReadRequest['payload']).expectedRevision} : undefined;
      const serialized = JSON.stringify(await invoke(request,createHostServices(bridge)));
      if (typeof serialized !== 'string') throw new Error('Invalid provider result');
      const result = parse<unknown>(serialized,resultDefinition);
      if (capability === 'configuration.validate' && (result as ConfigurationValidationResult).errors.some(error=>!declaration.configuration?.fields.some(field=>field.id === error.fieldID))) throw new Error('Unknown error field');
      if (capability === 'remote.read' && (result as RemoteReadResult).status === 'snapshot') {
        const snapshot = result as RemoteReadSnapshot;
        const target = originalTarget!;
        if (snapshot.remoteID !== target.targetID || snapshot.content.revision !== snapshot.revision || target.expectedRevision !== undefined && snapshot.revision !== target.expectedRevision) throw new Error('Remote snapshot identity mismatch');
      }
      return result;
    }});
    capabilities.push(capability);
  }
  if (!capabilities.length) throw new Error('Implement at least one provider or omit providers');
  return {providers:Object.freeze(captured) as Readonly<IntegrationProviders>,providerCapabilities:Object.freeze(capabilities)};
}
