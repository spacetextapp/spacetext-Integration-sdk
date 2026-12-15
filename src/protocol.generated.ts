export type ProtocolEnvelope =
  | PrepareRequest
  | PrepareResponse
  | ApplyRequest
  | ApplyResponse
  | VerifyRequest
  | VerifyResponse
  | SyncPrepareRequest
  | SyncPrepareResponse
  | SyncApplyRequest
  | SyncApplyResponse
  | SyncVerifyRequest
  | SyncVerifyResponse;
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
export type SyncPrepareRequest = SyncEnvelopeBase & {
  phase: "prepare";
  direction: "request";
  payload: SyncPrepareInput;
};
export type SyncPrepareInput =
  | {
      kind: "analyze";
      analysisID: Identity;
      analysisGeneration: number;
      inputDigest: Digest;
      input: {
        local: SyncRepresentation;
        remote: SyncRepresentation;
        baseLocal?: SyncRepresentation;
        baseRemote?: SyncRepresentation;
      };
      mappingVersion: Version;
    }
  | {
      kind: "materialize";
      analysisID: Identity;
      analysisGeneration: number;
      inputDigest: Digest;
      comparisonDigest: Digest;
      resolution: SyncResolution;
      planContext: {
        operationID: Identity;
        integrationID: Identity;
        packageVersion: Version;
        targetID: Identity;
        mappingVersion: Version;
        remotePrecondition: SyncPrecondition;
      };
    };
export type Digest = string;
export type SyncRepresentation =
  | {
      kind: "file";
      content: ContentHandle;
      byteLength: number;
      format:
        | {
            kind: "binary";
          }
        | {
            kind: "text";
            encoding: Version;
            /**
             * @maxItems 8
             */
            bom: number[];
            newline: "lf" | "crlf" | "cr" | "mixed";
          };
    }
  | {
      kind: "structured";
      content: ContentHandle;
      byteLength: number;
      revision: Version;
      mappingVersion: Version;
    };
export type SyncPrecondition =
  | {
      kind: "absent";
    }
  | {
      kind: "version";
      version:
        | {
            kind: "fixed";
            value: Version;
          }
        | {
            kind: "prior-result";
            childID: Identity;
            field: "writtenVersion";
          };
    };
export type SyncPrepareResponse = SyncEnvelopeBase & {
  phase: "prepare";
  direction: "response";
  payload: SyncPrepareResult;
};
export type SyncPrepareResult =
  | SyncComparison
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
      plan: SyncPlanProposal;
    };
export type SyncTarget =
  | {
      kind: "fixed";
      id: Identity;
    }
  | {
      kind: "prior-result";
      childID: Identity;
      field: "remoteID";
    };
export type SyncChildBody =
  | {
      kind: "fixed";
      content: ContentHandle;
    }
  | {
      kind: "derived";
      /**
       * @maxItems 32
       */
      sources: ContentHandle[];
      mappingVersion: Version;
      /**
       * @maxItems 32
       */
      predecessors: {
        childID: Identity;
        /**
         * @maxItems 2
         */
        fields: ("remoteID" | "writtenVersion")[];
      }[];
      maximumBytes: number;
    };
export type SyncApplyRequest = SyncEnvelopeBase & {
  phase: "apply";
  direction: "request";
  payload: SyncApplyInput;
};
export type SyncPlan = SyncPlanProposal & {
  /**
   * @maxItems 32
   */
  children: SyncPlanChild[];
};
export type SyncPlanChild = SyncPlanChildProposal & {
  childID: Identity;
};
export type SyncApplyResponse = SyncEnvelopeBase & {
  phase: "apply";
  direction: "response";
  payload: SyncChildReceipt;
};
export type SyncVerifyRequest = SyncEnvelopeBase & {
  phase: "verify";
  direction: "request";
  payload: SyncVerifyInput;
};
export type SyncVerifyResponse = SyncEnvelopeBase & {
  phase: "verify";
  direction: "response";
  payload: SyncVerifyResult;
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
export interface SyncEnvelopeBase {
  protocolVersion: "1";
  hostAPIVersion: "1";
  callID: Identity;
  runID: Identity;
  operationID: Identity;
  integrationID: Identity;
  packageVersion: Version;
  module: "sync";
  deadlineEpochMilliseconds: number;
  cancellationID: Identity;
  /**
   * @maxItems 32
   */
  capabilityReferences: Identity[];
}
export interface SyncResolution {
  resolutionID: Identity;
  analysisID: Identity;
  analysisGeneration: number;
  inputDigest: Digest;
  comparisonDigest: Digest;
  kind: "local" | "remote" | "merged" | "copy";
  effect: "none" | "local" | "remote" | "both";
  content: ContentHandle;
}
export interface SyncComparison {
  kind: "comparison";
  analysisID: Identity;
  analysisGeneration: number;
  inputDigest: Digest;
  representations: {
    local: SyncRepresentation;
    remote: SyncRepresentation;
    baseLocal?: SyncRepresentation;
    baseRemote?: SyncRepresentation;
  };
  mapping: {
    kind: "identity";
  };
}
export interface SyncPlanProposal {
  planID: Identity;
  operationID: Identity;
  integrationID: Identity;
  packageVersion: Version;
  analysisID: Identity;
  analysisGeneration: number;
  inputDigest: Digest;
  comparisonDigest: Digest;
  resolutionID: Identity;
  resolutionDigest: Digest;
  effect: "none" | "local" | "remote" | "both";
  localCandidate: ContentHandle;
  preparedContent: ContentHandle;
  summary: string;
  /**
   * @maxItems 32
   */
  losses: string[];
  /**
   * @maxItems 32
   */
  children: SyncPlanChildProposal[];
}
export interface SyncPlanChildProposal {
  slotID: Identity;
  kind: "create-document" | "update-document" | "upload-resource" | "attach-resource" | "update-title";
  target: SyncTarget;
  /**
   * @maxItems 32
   */
  sources: ContentHandle[];
  body: SyncChildBody;
  method: "GET" | "HEAD" | "POST" | "PUT" | "PATCH" | "DELETE";
  origin: string;
  precondition: SyncPrecondition;
  parameterDigest: Digest;
}
export interface SyncApplyInput {
  plan: SyncPlan;
  child: SyncPlanChild;
  /**
   * @maxItems 32
   */
  acceptedPredecessors: SyncChildReceipt[];
}
export interface SyncChildReceipt {
  childID: Identity;
  writeBinding?: WriteBinding;
  fact: "confirmed" | "not-written" | "unknown";
  remoteID?: Identity;
  writtenVersion?: Version;
  reason?: string;
  reconciliation?: Reconciliation;
}
export interface WriteBinding {
  bindingID: Identity;
  childID: Identity;
  planDigest: Digest;
  resolvedParameterDigest: Digest;
}
export interface SyncVerifyInput {
  plan: SyncPlan;
  /**
   * @maxItems 32
   */
  childFacts: SyncChildFact[];
  localSave: "saved" | "failed" | "not-required";
}
export interface SyncChildFact {
  childID: Identity;
  parameterDigest: Digest;
  writeBinding?: WriteBinding;
  fact: "confirmed" | "not-written" | "unknown" | "not-started";
}
export interface SyncVerifyResult {
  /**
   * @maxItems 32
   */
  childFacts: SyncChildFact[];
  currentTarget: "matches-plan" | "changed" | "missing" | "unknown";
  remoteID?: Identity;
  observedVersion?: Version;
  remoteSnapshot?: ContentHandle;
}
