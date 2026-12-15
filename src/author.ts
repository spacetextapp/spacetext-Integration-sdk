import type { ConfigurationDeclaration, AccountDeclaration } from './provider-types.generated.js';
import { captureProviders, validateProviderDeclarations, type IntegrationProviders } from './providers.js';
import { createHostServices, type HostServices } from './host-services.js';
import type {
  PrepareRequest, PrepareResult, ApplyRequest, Receipt, VerifyRequest, VerifyResult,
  SyncPrepareRequest, SyncPrepareResult, SyncApplyRequest, SyncChildReceipt, SyncVerifyRequest, SyncVerifyResult
} from './protocol.generated.js';
export interface WriteModule<Operations = HostServices> {
  prepare(request: Readonly<PrepareRequest>, ops: Operations): Promise<PrepareResult>;
  apply(request: Readonly<ApplyRequest>, ops: Operations): Promise<Receipt>;
  verify(request: Readonly<VerifyRequest>, ops: Operations): Promise<VerifyResult>;
}
export interface SyncModule<Operations = HostServices> {
  prepare(request: Readonly<SyncPrepareRequest>, ops: Operations): Promise<SyncPrepareResult>;
  apply(request: Readonly<SyncApplyRequest>, ops: Operations): Promise<SyncChildReceipt>;
  verify(request: Readonly<SyncVerifyRequest>, ops: Operations): Promise<SyncVerifyResult>;
}
export interface IntegrationModules<Operations = HostServices> {
  create?: WriteModule<Operations>;
  publish?: WriteModule<Operations>;
  sync?: SyncModule<Operations>;
  import?: WriteModule<Operations>;
}
export interface IntegrationDeclaration {
  id: string;
  packageVersion: string;
  mappingVersion: string;
  hostAPIVersion: '1';
  contentTypes: readonly string[];
  authentication: 'none' | 'host-account';
  networkOrigins: readonly string[];
  configuration?: ConfigurationDeclaration;
  account?: AccountDeclaration;
}
export type AuthorDeclaration = Omit<IntegrationDeclaration, 'packageVersion' | 'hostAPIVersion'> & Partial<Pick<IntegrationDeclaration, 'packageVersion' | 'hostAPIVersion'>>;
export type OperationName = keyof IntegrationModules;
type AnyModule<Operations = HostServices> = WriteModule<Operations> | SyncModule<Operations>;

export function defineIntegration(input: { declaration: AuthorDeclaration; modules: IntegrationModules; providers?: IntegrationProviders }) {
  if (Object.keys(input).some(k => !['declaration','modules','providers'].includes(k))) throw new Error('Unknown definition field');
  const allowed = ['create', 'publish', 'sync', 'import'] as const;
  const keys = Object.keys(input.modules);
  if (!keys.length || keys.some(k => !allowed.includes(k as OperationName))) throw new Error('Implement at least one supported module');
  const capturedModules: Partial<Record<OperationName, AnyModule>> = {};
  for (const key of keys) {
    const module = input.modules[key as OperationName];
    const stages = ['prepare', 'apply', 'verify'] as const;
    if (!module || ![Object.prototype, null].includes(Object.getPrototypeOf(module)) || Reflect.ownKeys(module).length !== stages.length) throw new Error(`Invalid module: ${key}`);
    const descriptors = Object.getOwnPropertyDescriptors(module);
    if (stages.some(stage => !descriptors[stage]?.enumerable || !('value' in descriptors[stage]) || typeof descriptors[stage].value !== 'function')) throw new Error(`Incomplete module: ${key}`);
    capturedModules[key as OperationName] = Object.freeze(Object.fromEntries(stages.map(stage => {
      const implementation = descriptors[stage]!.value as (request: unknown, services: HostServices) => Promise<unknown>;
      return [stage, (request: unknown, bridge: { request(frame: unknown): Promise<unknown> }) => implementation(request, createHostServices(bridge))];
    }))) as unknown as AnyModule;
  }
  const declaration = input.declaration;
  if (Object.keys(declaration).some(k => !['id','packageVersion','mappingVersion','hostAPIVersion','contentTypes','authentication','networkOrigins','configuration','account'].includes(k)) || !declaration.id || !declaration.packageVersion || !declaration.mappingVersion || declaration.hostAPIVersion !== '1' || !['none','host-account'].includes(declaration.authentication) || !declaration.contentTypes.length) throw new Error('Invalid declaration');
  for (const origin of declaration.networkOrigins) if (origin.length > 2048 || !/^https:\/\/[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?(?::[1-9][0-9]{0,4})?$/.test(origin)) throw new Error('Expected HTTPS origins');
  validateProviderDeclarations(declaration);
  function freezeData<T>(value: T): T {
    if (value && typeof value === 'object') { for (const child of Object.values(value)) freezeData(child); Object.freeze(value); }
    return value;
  }
  const snapshot = freezeData(JSON.parse(JSON.stringify(declaration)) as IntegrationDeclaration);
  const providerDefinition = input.providers === undefined ? undefined : captureProviders(input.providers,snapshot);
  return Object.freeze({
    declaration: snapshot,
    modules: Object.freeze(capturedModules),
    capabilities: Object.freeze(keys as OperationName[]),
    ...providerDefinition,
  });
}
