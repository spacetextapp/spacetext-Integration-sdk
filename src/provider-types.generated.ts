export type ProtocolEnvelope = ProviderRequest | ProviderResponse | ProviderDeclarations;
export type ProviderRequest =
  ConfigurationValidationRequest | AccountResolveRequest | LocationsQueryRequest | RemoteReadRequest;
export type Identity = string;
export type Version = string;
export type ConfigurationValue =
  | {
      fieldID: Identity;
      value: string;
    }
  | {
      fieldID: Identity;
      value: boolean;
    };
export type ProviderResponse =
  ConfigurationValidationResponse | AccountResolveResponse | LocationsQueryResponse | RemoteReadResponse;
export type AccountResolveResult = AccountConnected | ProviderUnavailable;
export type RemoteReadResult = RemoteReadSnapshot | ProviderUnavailable;
export type ConfigurationField = TextField | UrlField | ChoiceField | BooleanField | LocationField;

export interface ConfigurationValidationRequest {
  protocolVersion: "1";
  hostAPIVersion: "1";
  requestID: Identity;
  generation: number;
  installationID: Identity;
  installationGeneration: number;
  integrationID: Identity;
  packageVersion: Version;
  provider: "configuration.validate";
  payload: ConfigurationValidationInput;
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
}
export interface ConfigurationValidationInput {
  /**
   * @maxItems 32
   */
  values: ConfigurationValue[];
  accountID?: Identity;
}
export interface AccountResolveRequest {
  protocolVersion: "1";
  hostAPIVersion: "1";
  requestID: Identity;
  generation: number;
  installationID: Identity;
  installationGeneration: number;
  integrationID: Identity;
  packageVersion: Version;
  provider: "account.resolve";
  payload: AccountResolveInput;
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
}
export interface AccountResolveInput {
  accountID: Identity;
  methodID: Identity;
}
export interface LocationsQueryRequest {
  protocolVersion: "1";
  hostAPIVersion: "1";
  requestID: Identity;
  generation: number;
  installationID: Identity;
  installationGeneration: number;
  integrationID: Identity;
  packageVersion: Version;
  provider: "locations.query";
  payload: LocationsQueryInput;
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
}
export interface LocationsQueryInput {
  fieldID: Identity;
  /**
   * @maxItems 32
   */
  values: ConfigurationValue[];
  accountID?: Identity;
  search?: string;
  parentID?: Identity;
  cursor?: string;
}
export interface RemoteReadRequest {
  protocolVersion: "1";
  hostAPIVersion: "1";
  requestID: Identity;
  generation: number;
  installationID: Identity;
  installationGeneration: number;
  integrationID: Identity;
  packageVersion: Version;
  provider: "remote.read";
  payload: RemoteReadInput;
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
}
export interface RemoteReadInput {
  targetID: Identity;
  /**
   * @maxItems 32
   */
  values: ConfigurationValue[];
  accountID?: Identity;
  expectedRevision?: Version;
}
export interface ConfigurationValidationResponse {
  protocolVersion: "1";
  hostAPIVersion: "1";
  requestID: Identity;
  generation: number;
  installationID: Identity;
  installationGeneration: number;
  integrationID: Identity;
  packageVersion: Version;
  provider: "configuration.validate";
  payload: ConfigurationValidationResult;
}
export interface ConfigurationValidationResult {
  /**
   * @maxItems 32
   */
  errors: FieldError[];
}
export interface FieldError {
  fieldID: Identity;
  code: "required" | "invalid" | "unavailable" | "permission-denied";
  message: string;
}
export interface AccountResolveResponse {
  protocolVersion: "1";
  hostAPIVersion: "1";
  requestID: Identity;
  generation: number;
  installationID: Identity;
  installationGeneration: number;
  integrationID: Identity;
  packageVersion: Version;
  provider: "account.resolve";
  payload: AccountResolveResult;
}
export interface AccountConnected {
  status: "connected";
  subjectID: Identity;
  displayName: string;
}
export interface ProviderUnavailable {
  status: "unavailable";
  reason: "not-found" | "permission-denied" | "authentication-required" | "unsupported" | "changed";
}
export interface LocationsQueryResponse {
  protocolVersion: "1";
  hostAPIVersion: "1";
  requestID: Identity;
  generation: number;
  installationID: Identity;
  installationGeneration: number;
  integrationID: Identity;
  packageVersion: Version;
  provider: "locations.query";
  payload: LocationsQueryResult;
}
export interface LocationsQueryResult {
  /**
   * @maxItems 100
   */
  items: LocationItem[];
  nextCursor?: string;
}
export interface LocationItem {
  id: Identity;
  name: string;
  description?: string;
  expandable: boolean;
  selectable: boolean;
  unavailableReason?: string;
}
export interface RemoteReadResponse {
  protocolVersion: "1";
  hostAPIVersion: "1";
  requestID: Identity;
  generation: number;
  installationID: Identity;
  installationGeneration: number;
  integrationID: Identity;
  packageVersion: Version;
  provider: "remote.read";
  payload: RemoteReadResult;
}
export interface RemoteReadSnapshot {
  status: "snapshot";
  remoteID: Identity;
  revision: Version;
  content: ContentHandle;
}
export interface ContentHandle {
  handle: Identity;
  digest: string;
  revision: Version;
}
export interface ProviderDeclarations {
  authentication: "none" | "host-account";
  /**
   * @maxItems 32
   */
  networkOrigins: string[];
  configuration?: ConfigurationDeclaration;
  account?: AccountDeclaration;
}
export interface ConfigurationDeclaration {
  /**
   * @maxItems 32
   */
  fields: ConfigurationField[];
}
export interface TextField {
  id: Identity;
  role: "title" | "location" | "mode" | "resource-policy" | "alias" | "extension";
  label: string;
  required: boolean;
  /**
   * @maxItems 32
   */
  dependsOn?: Identity[];
  kind: "text";
  default?: string;
}
export interface UrlField {
  id: Identity;
  role: "title" | "location" | "mode" | "resource-policy" | "alias" | "extension";
  label: string;
  required: boolean;
  /**
   * @maxItems 32
   */
  dependsOn?: Identity[];
  kind: "url";
  default?: string;
}
export interface ChoiceField {
  id: Identity;
  role: "title" | "location" | "mode" | "resource-policy" | "alias" | "extension";
  label: string;
  required: boolean;
  /**
   * @maxItems 32
   */
  dependsOn?: Identity[];
  kind: "choice";
  default?: string;
  /**
   * @maxItems 64
   */
  options: FieldOption[];
}
export interface FieldOption {
  value: string;
  label: string;
}
export interface BooleanField {
  id: Identity;
  role: "title" | "location" | "mode" | "resource-policy" | "alias" | "extension";
  label: string;
  required: boolean;
  /**
   * @maxItems 32
   */
  dependsOn?: Identity[];
  kind: "boolean";
  default?: boolean;
}
export interface LocationField {
  id: Identity;
  role: "title" | "location" | "mode" | "resource-policy" | "alias" | "extension";
  label: string;
  required: boolean;
  /**
   * @maxItems 32
   */
  dependsOn?: Identity[];
  kind: "location";
}
export interface AccountDeclaration {
  /**
   * @maxItems 8
   */
  methods: (BearerTokenMethod | OAuth2Method | HostPlatformMethod)[];
}
export interface BearerTokenMethod {
  id: Identity;
  kind: "bearer-token";
  label: string;
}
export interface OAuth2Method {
  id: Identity;
  kind: "oauth2";
  label: string;
  authorizationEndpoint: string;
  tokenEndpoint: string;
  refreshEndpoint?: string;
  /**
   * @maxItems 32
   */
  scopes: string[];
  tokenRequestEncoding: "form" | "json";
  clientAuthentication: "none" | "body" | "basic";
  pkce: "S256";
  clientConfiguration: "public-client" | "user-application";
  clientID?: string;
}
export interface HostPlatformMethod {
  id: Identity;
  kind: "host-platform";
  label: string;
  provider: "google" | "feishu";
  flow: "browser-pkce" | "device-registration";
  /**
   * @maxItems 32
   */
  scopes: string[];
}
