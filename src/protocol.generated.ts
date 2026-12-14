export type ProtocolEnvelope =
  PrepareRequest | PrepareResponse | ApplyRequest | ApplyResponse | VerifyRequest | VerifyResponse;
export type Identity = string;
export type Version = string;
export type PrepareResult =
  | {
      status: "no-change";
      reason: string;
    }
  | {
      status: "blocked";
      code: "unsupported" | "conflict" | "permission" | "invalid-input";
      reason: string;
    }
  | {
      status: "plan";
      plan: Plan;
    };
export type Receipt =
  | {
      status: "confirmed";
      operationID: Identity;
      remoteID: Identity;
      writtenVersion: Version;
      reconciliation: Reconciliation;
    }
  | {
      status: "not-written";
      operationID: Identity;
      reason: string;
    }
  | {
      status: "unknown";
      operationID: Identity;
      reconciliation: Reconciliation;
    };

export interface PrepareRequest {
  protocolVersion: "1";
  hostAPIVersion: "1";
  callID: Identity;
  runID: Identity;
  operationID: Identity;
  integrationID: Identity;
  packageVersion: Version;
  module: "create" | "publish" | "sync" | "import";
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
  phase: "prepare";
  direction: "request";
  payload: PrepareInput;
}
export interface PrepareInput {
  snapshot: ContentHandle;
  accountID?: Identity;
  targetID: Identity;
  mappingVersion: Version;
  remotePrecondition:
    | {
        kind: "absent";
      }
    | {
        kind: "version";
        version: Version;
      };
  resourcePolicy: "none" | "approved-handles";
  /**
   * @maxItems 32
   */
  resources: ContentHandle[];
  /**
   * @maxItems 32
   */
  destinations: Destination[];
}
export interface ContentHandle {
  handle: Identity;
  digest: string;
  revision: Version;
}
export interface Destination {
  origin: string;
  purpose: "content" | "resource";
}
export interface PrepareResponse {
  protocolVersion: "1";
  hostAPIVersion: "1";
  callID: Identity;
  runID: Identity;
  operationID: Identity;
  integrationID: Identity;
  packageVersion: Version;
  module: "create" | "publish" | "sync" | "import";
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
  phase: "prepare";
  direction: "response";
  payload: PrepareResult;
}
export interface Plan {
  planID: Identity;
  operationID: Identity;
  integrationID: Identity;
  packageVersion: Version;
  snapshot: ContentHandle;
  accountID?: Identity;
  targetID: Identity;
  mappingVersion: Version;
  remotePrecondition:
    | {
        kind: "absent";
      }
    | {
        kind: "version";
        version: Version;
      };
  resourcePolicy: "none" | "approved-handles";
  /**
   * @maxItems 32
   */
  resources: ContentHandle[];
  /**
   * @maxItems 32
   */
  destinations: Destination[];
  summary: string;
  /**
   * @maxItems 32
   */
  losses: string[];
  preparedContent: ContentHandle;
}
export interface ApplyRequest {
  protocolVersion: "1";
  hostAPIVersion: "1";
  callID: Identity;
  runID: Identity;
  operationID: Identity;
  integrationID: Identity;
  packageVersion: Version;
  module: "create" | "publish" | "sync" | "import";
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
  phase: "apply";
  direction: "request";
  payload: ApplyInput;
}
export interface ApplyInput {
  plan: Plan;
  reviewGrantID: Identity;
}
export interface ApplyResponse {
  protocolVersion: "1";
  hostAPIVersion: "1";
  callID: Identity;
  runID: Identity;
  operationID: Identity;
  integrationID: Identity;
  packageVersion: Version;
  module: "create" | "publish" | "sync" | "import";
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
  phase: "apply";
  direction: "response";
  payload: Receipt;
}
export interface Reconciliation {
  operationID: Identity;
  token: string;
}
export interface VerifyRequest {
  protocolVersion: "1";
  hostAPIVersion: "1";
  callID: Identity;
  runID: Identity;
  operationID: Identity;
  integrationID: Identity;
  packageVersion: Version;
  module: "create" | "publish" | "sync" | "import";
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
  phase: "verify";
  direction: "request";
  payload: VerifyInput;
}
export interface VerifyInput {
  plan: Plan;
  receipt?: Receipt;
  localSave: "saved" | "failed" | "not-required";
}
export interface VerifyResponse {
  protocolVersion: "1";
  hostAPIVersion: "1";
  callID: Identity;
  runID: Identity;
  operationID: Identity;
  integrationID: Identity;
  packageVersion: Version;
  module: "create" | "publish" | "sync" | "import";
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
  phase: "verify";
  direction: "response";
  payload: VerifyResult;
}
export interface VerifyResult {
  originalOperation: "confirmed" | "not-written" | "unknown";
  currentTarget: "matches-plan" | "changed" | "missing" | "unknown";
  remoteID?: Identity;
  observedVersion?: Version;
  remoteSnapshot?: ContentHandle;
}
