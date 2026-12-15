import { decodeWireUTF8, validateProtocolValue, type HTTPResult } from './host-services.js';
import type {
  ContentHandle,
  Digest,
  Identity,
  Reconciliation,
  SyncApplyChild,
  SyncApplyRequest,
  SyncApplyResponse,
  SyncChildFact,
  SyncChildReceipt,
  SyncConfirmedChildReceipt,
  SyncPlan,
  SyncPlanChild,
  SyncPlanChildProposal,
  SyncPlanContext,
  SyncPlanProposal,
  SyncPlanWrite,
  SyncPrepareInput,
  SyncPrepareRequest,
  SyncPrepareResponse,
  SyncVerifyRequest,
  SyncVerifyResponse,
  SyncVerifyResult,
  Version,
  WriteBinding
} from './protocol.generated.js';

type FrameInput = string | Uint8Array;
type SyncEnvelope = Readonly<
  Pick<
    SyncPrepareRequest,
    | 'protocolVersion'
    | 'hostAPIVersion'
    | 'callID'
    | 'runID'
    | 'operationID'
    | 'integrationID'
    | 'packageVersion'
    | 'module'
    | 'deadlineEpochMilliseconds'
    | 'cancellationID'
    | 'capabilityReferences'
  >
> & { readonly phase: 'prepare' | 'apply' | 'verify' };

type PredecessorField = 'remoteID' | 'writtenVersion';

export interface SyncPlanProposalDetails {
  readonly localCandidate: ContentHandle;
  readonly preparedContent: ContentHandle;
  readonly summary: string;
  readonly losses?: readonly string[];
  readonly write?: SyncPlanWrite;
  readonly children?: readonly SyncPlanChildProposal[];
}

export type SyncChildOutcome =
  | {
      readonly fact: 'confirmed';
      readonly remoteID?: Identity;
      readonly writtenVersion?: Version;
      readonly reconciliation?: Reconciliation;
      readonly observationDigest?: Digest;
    }
  | {
      readonly fact: 'unknown';
      readonly reconciliation?: Reconciliation;
      readonly observationDigest?: Digest;
    }
  | {
      readonly fact: 'not-written';
      readonly reason?: string;
      readonly reconciliation?: Reconciliation;
      readonly observationDigest?: Digest;
    };

export interface SyncVerifyObservation {
  readonly childFacts: readonly SyncChildFact[];
  readonly currentTarget: SyncVerifyResult['currentTarget'];
  readonly remoteID?: Identity;
  readonly observedVersion?: Version;
  readonly remoteSnapshot?: ContentHandle;
}

const envelopeFields = [
  'protocolVersion',
  'hostAPIVersion',
  'callID',
  'runID',
  'operationID',
  'integrationID',
  'packageVersion',
  'module',
  'deadlineEpochMilliseconds',
  'cancellationID',
  'capabilityReferences',
  'phase'
] as const;

const planContextFields = [
  'planID',
  'operationID',
  'integrationID',
  'packageVersion',
  'packageDigest',
  'artifactDigest',
  'installationID',
  'installationEpoch',
  'installationGeneration',
  'accountID',
  'bindingID',
  'targetID',
  'mappingVersion',
  'remotePrecondition',
  'resources',
  'destinations'
] as const;

function expect(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function requireRecord(value: unknown, message: string): asserts value is Record<string, unknown> {
  expect(value !== null && typeof value === 'object' && !Array.isArray(value), message);
}

function requireFields(value: unknown, allowed: readonly string[], label: string): asserts value is Record<string, unknown> {
  requireRecord(value, `Invalid ${label}`);
  for (const key of Object.keys(value)) expect(allowed.includes(key), `Unknown ${label} field: ${key}`);
}

function deepEqual(left: unknown, right: unknown): boolean {
  if (left === right) return true;
  if (Array.isArray(left) || Array.isArray(right)) {
    return Array.isArray(left)
      && Array.isArray(right)
      && left.length === right.length
      && left.every((value, index) => deepEqual(value, right[index]));
  }
  if (left === null || right === null || typeof left !== 'object' || typeof right !== 'object') return false;
  const leftRecord = left as Record<string, unknown>;
  const rightRecord = right as Record<string, unknown>;
  const leftKeys = Object.keys(leftRecord);
  return leftKeys.length === Object.keys(rightRecord).length
    && leftKeys.every(key => Object.hasOwn(rightRecord, key) && deepEqual(leftRecord[key], rightRecord[key]));
}

function plain<T>(value: T): T {
  const text = JSON.stringify(value);
  expect(typeof text === 'string', 'Sync value is not serializable');
  return JSON.parse(text) as T;
}

function parseFrame<T>(input: FrameInput, definition: string): T {
  const value: unknown = JSON.parse(decodeWireUTF8(input));
  expect(validateProtocolValue(definition, value), 'Invalid sync protocol frame');
  return value as T;
}

function assertCorrelation(request: SyncEnvelope, response: SyncEnvelope): void {
  for (const field of envelopeFields) {
    expect(deepEqual(request[field], response[field]), `Sync envelope mismatch: ${field}`);
  }
}

function assertPlanEnvelope(
  plan: Pick<SyncPlan | SyncPlanProposal, 'operationID' | 'integrationID' | 'packageVersion'>,
  envelope: Pick<SyncEnvelope, 'operationID' | 'integrationID' | 'packageVersion'>
): void {
  expect(plan.operationID === envelope.operationID, 'Sync plan operation mismatch');
  expect(plan.integrationID === envelope.integrationID, 'Sync plan integration mismatch');
  expect(plan.packageVersion === envelope.packageVersion, 'Sync plan package mismatch');
}

function assertPlanContextEnvelope(context: SyncPlanContext, envelope: SyncEnvelope): void {
  expect(context.operationID === envelope.operationID, 'Sync plan context operation mismatch');
  expect(context.integrationID === envelope.integrationID, 'Sync plan context integration mismatch');
  expect(context.packageVersion === envelope.packageVersion, 'Sync plan context package mismatch');
}

function assertUniqueSlots(children: readonly { readonly slotID: string }[] | undefined): void {
  if (!children) return;
  const slots = new Set<string>();
  for (const child of children) {
    expect(!slots.has(child.slotID), 'Duplicate sync slot ID');
    slots.add(child.slotID);
  }
}

function assertPairedBases(
  representations: { readonly baseLocal?: unknown; readonly baseRemote?: unknown },
  message: string
): void {
  expect((representations.baseLocal === undefined) === (representations.baseRemote === undefined), message);
}

function hasRemoteEffect(effect: SyncPlan['effect']): boolean {
  return effect === 'remote' || effect === 'both';
}

function assertProposalEffect(plan: SyncPlanProposal): void {
  expect(
    !(plan.write !== undefined && plan.children !== undefined),
    'Sync plan proposal must declare write or children, not both'
  );
  if (hasRemoteEffect(plan.effect)) {
    expect(
      plan.write !== undefined || (plan.children?.length ?? 0) > 0,
      'Sync plan with remote effect requires write or children'
    );
  } else {
    expect(
      plan.write === undefined && (plan.children?.length ?? 0) === 0,
      'Sync plan without remote effect must not declare remote writes'
    );
  }
}

function assertFinalPlanEffect(plan: SyncPlan): void {
  if (hasRemoteEffect(plan.effect)) {
    expect(plan.children.length > 0, 'Sync plan with remote effect requires children');
  } else {
    expect(plan.write === undefined, 'Sync plan without remote effect must not declare write');
    expect(plan.children.length === 0, 'Sync plan without remote effect must not declare children');
  }
}

function assertFinalPlan(plan: SyncPlan, envelope: SyncEnvelope): void {
  assertPlanEnvelope(plan, envelope);
  assertFinalPlanEffect(plan);
  const childIDs = new Set<string>();
  const slotIDs = new Set<string>();
  for (const child of plan.children) {
    expect(!childIDs.has(child.childID), 'Duplicate sync child ID');
    expect(!slotIDs.has(child.slotID), 'Duplicate sync slot ID');
    if (child.target.kind === 'prior-result') {
      expect(childIDs.has(child.target.childID), 'Sync target references an unknown or later child');
    }
    if (child.precondition.kind === 'version' && child.precondition.version.kind === 'prior-result') {
      expect(childIDs.has(child.precondition.version.childID), 'Sync precondition references an unknown or later child');
    }
    if (child.body.kind === 'derived') {
      for (const predecessor of child.body.predecessors) {
        expect(childIDs.has(predecessor.childID), 'Sync body references an unknown or later child');
      }
    }
    childIDs.add(child.childID);
    slotIDs.add(child.slotID);
  }
}

function assertProposal(plan: SyncPlanProposal, envelope: SyncEnvelope): void {
  assertPlanEnvelope(plan, envelope);
  assertProposalEffect(plan);
  assertUniqueSlots(plan.children);
}

function validateMaterialize(
  payload: Extract<SyncPrepareInput, { readonly kind: 'materialize' }>,
  envelope: SyncEnvelope
): void {
  expect(payload.resolution.analysisID === payload.analysisID, 'Sync resolution analysis mismatch');
  expect(payload.resolution.analysisGeneration === payload.analysisGeneration, 'Sync resolution generation mismatch');
  expect(payload.resolution.inputDigest === payload.inputDigest, 'Sync resolution input digest mismatch');
  expect(payload.resolution.comparisonDigest === payload.comparisonDigest, 'Sync resolution comparison digest mismatch');
  assertPlanContextEnvelope(payload.planContext, envelope);
}

function assertProposalMatchesMaterialize(plan: SyncPlanProposal, payload: Extract<SyncPrepareInput, { readonly kind: 'materialize' }>): void {
  const proposal = plan as unknown as Record<string, unknown>;
  const context = payload.planContext as unknown as Record<string, unknown>;
  for (const field of planContextFields) {
    expect(deepEqual(proposal[field], context[field]), `Sync plan context mismatch: ${field}`);
  }
  expect(plan.analysisID === payload.analysisID, 'Sync proposal analysis mismatch');
  expect(plan.analysisGeneration === payload.analysisGeneration, 'Sync proposal generation mismatch');
  expect(plan.inputDigest === payload.inputDigest, 'Sync proposal input digest mismatch');
  expect(plan.comparisonDigest === payload.comparisonDigest, 'Sync proposal comparison digest mismatch');
  expect(plan.resolutionID === payload.resolution.resolutionID, 'Sync proposal resolution mismatch');
  expect(plan.resolutionDigest === payload.resolutionDigest, 'Sync proposal resolution digest mismatch');
  expect(plan.effect === payload.resolution.effect, 'Sync proposal effect mismatch');
}

function findPlannedChild(plan: SyncPlan, childID: string): { child: SyncPlanChild; index: number } {
  const index = plan.children.findIndex(child => child.childID === childID);
  expect(index >= 0, 'Unknown sync child');
  return { child: plan.children[index]!, index };
}

function collectPredecessorRequirements(child: SyncPlanChild): Map<string, Set<PredecessorField>> {
  const requirements = new Map<string, Set<PredecessorField>>();
  function add(childID: string, field?: PredecessorField): void {
    const fields = requirements.get(childID) ?? new Set<PredecessorField>();
    if (field !== undefined) fields.add(field);
    requirements.set(childID, fields);
  }
  if (child.target.kind === 'prior-result') add(child.target.childID, 'remoteID');
  if (child.precondition.kind === 'version' && child.precondition.version.kind === 'prior-result') {
    add(child.precondition.version.childID, 'writtenVersion');
  }
  if (child.body.kind === 'derived') {
    for (const predecessor of child.body.predecessors) {
      add(predecessor.childID);
      for (const field of predecessor.fields) add(predecessor.childID, field);
    }
  }
  return requirements;
}

function assertApplyChild(
  planned: SyncPlanChild,
  child: SyncApplyChild,
  receipts: ReadonlyMap<string, SyncConfirmedChildReceipt>
): void {
  expect(planned.slotID === child.slotID, 'Sync child slot mismatch');
  expect(planned.kind === child.kind, 'Sync child kind mismatch');
  expect(deepEqual(planned.sources, child.sources), 'Sync child sources mismatch');
  expect(deepEqual(planned.body, child.body), 'Sync child body mismatch');
  expect(planned.method === child.method, 'Sync child method mismatch');
  expect(planned.origin === child.origin, 'Sync child origin mismatch');
  if (planned.target.kind === 'fixed') {
    expect(planned.target.id === child.target.id, 'Sync child target mismatch');
  } else {
    const targetID = receipts.get(planned.target.childID)?.remoteID;
    expect(targetID !== undefined, 'Missing resolved sync target ID');
    expect(child.target.id === targetID, 'Sync child target resolution mismatch');
  }
  if (planned.precondition.kind === 'absent') {
    expect(child.precondition.kind === 'absent', 'Sync child precondition mismatch');
  } else if (planned.precondition.version.kind === 'fixed') {
    expect(
      child.precondition.kind === 'version' && child.precondition.version.value === planned.precondition.version.value,
      'Sync child precondition mismatch'
    );
  } else {
    const writtenVersion = receipts.get(planned.precondition.version.childID)?.writtenVersion;
    expect(writtenVersion !== undefined, 'Missing resolved sync written version');
    expect(
      child.precondition.kind === 'version' && child.precondition.version.value === writtenVersion,
      'Sync child precondition resolution mismatch'
    );
  }
}

function assertBinding(
  binding: WriteBinding,
  childID: string,
  planDigest?: string,
  seenBindingIDs?: Set<string>
): void {
  expect(validateProtocolValue('WriteBinding', binding), 'Invalid sync write binding');
  expect(binding.childID === childID, 'Sync write binding child mismatch');
  if (planDigest !== undefined) expect(binding.planDigest === planDigest, 'Sync write binding plan digest mismatch');
  if (seenBindingIDs !== undefined) {
    expect(!seenBindingIDs.has(binding.bindingID), 'Duplicate sync write binding ID');
    seenBindingIDs.add(binding.bindingID);
  }
}

function assertReconciliation(reconciliation: Reconciliation | undefined, operationID: string): void {
  if (reconciliation) expect(reconciliation.operationID === operationID, 'Sync reconciliation operation mismatch');
}

function validateApplyRequest(request: Readonly<SyncApplyRequest>): void {
  const { plan, child, acceptedPredecessors } = request.payload;
  assertFinalPlan(plan, request);
  const planned = findPlannedChild(plan, child.childID);
  const requirements = collectPredecessorRequirements(planned.child);
  const receipts = new Map<string, SyncConfirmedChildReceipt>();
  const bindingIDs = new Set<string>();
  for (const predecessor of acceptedPredecessors) {
    expect(!receipts.has(predecessor.childID), 'Duplicate sync predecessor');
    const prior = findPlannedChild(plan, predecessor.childID);
    expect(prior.index < planned.index, 'Sync predecessor is not prior to the current child');
    expect(requirements.has(predecessor.childID), 'Unexpected sync accepted predecessor');
    const fields = requirements.get(predecessor.childID)!;
    if (fields.has('remoteID')) expect(predecessor.remoteID !== undefined, 'Missing sync predecessor remote ID');
    if (fields.has('writtenVersion')) expect(predecessor.writtenVersion !== undefined, 'Missing sync predecessor written version');
    assertBinding(predecessor.writeBinding, predecessor.childID, child.planDigest, bindingIDs);
    assertReconciliation(predecessor.reconciliation, request.operationID);
    receipts.set(predecessor.childID, predecessor);
  }
  for (const childID of requirements.keys()) {
    expect(receipts.has(childID), 'Missing sync accepted predecessor');
  }
  assertApplyChild(planned.child, child, receipts);
}

function validateStandaloneFacts(facts: readonly SyncChildFact[]): void {
  const childIDs = new Set<string>();
  const bindingIDs = new Set<string>();
  let planDigest: string | undefined;
  for (const fact of facts) {
    expect(!childIDs.has(fact.childID), 'Duplicate sync child fact');
    childIDs.add(fact.childID);
    if ('writeBinding' in fact) {
      assertBinding(fact.writeBinding, fact.childID, undefined, bindingIDs);
      if (planDigest !== undefined) {
        expect(fact.writeBinding.planDigest === planDigest, 'Sync child fact plan digest mismatch');
      } else {
        planDigest = fact.writeBinding.planDigest;
      }
    }
  }
}

function validateFactsForPlan(plan: SyncPlan, facts: readonly SyncChildFact[]): void {
  validateStandaloneFacts(facts);
  const children = new Map(plan.children.map(child => [child.childID, child]));
  for (const fact of facts) {
    const child = children.get(fact.childID);
    expect(child !== undefined, 'Unknown sync child fact');
    if ('parameterDigest' in fact) {
      expect(fact.parameterDigest === child.parameterDigest, 'Sync fact parameter digest mismatch');
    }
    if ('writeBinding' in fact) {
      assertBinding(fact.writeBinding, fact.childID);
    }
  }
}

function validateVerifyRequest(request: Readonly<SyncVerifyRequest>): void {
  assertFinalPlan(request.payload.plan, request);
  validateFactsForPlan(request.payload.plan, request.payload.childFacts);
}

function assertVerifyResponseFacts(request: Readonly<SyncVerifyRequest>, facts: readonly SyncChildFact[]): void {
  validateFactsForPlan(request.payload.plan, facts);
  const requested = new Map(request.payload.childFacts.map(fact => [fact.childID, fact]));
  for (const fact of facts) {
    const original = requested.get(fact.childID);
    expect(original !== undefined, 'Sync verify response fact was not requested');
    if ('writeBinding' in original) {
      expect(
        'writeBinding' in fact && deepEqual(original.writeBinding, fact.writeBinding),
        'Sync verify response changed write binding'
      );
      expect(
        'parameterDigest' in fact && fact.parameterDigest === original.parameterDigest,
        'Sync verify response changed parameter digest'
      );
    } else {
      expect(!('writeBinding' in fact), 'Sync verify response introduced a write binding');
    }
  }
}

function validatePreparedRequest(request: Readonly<SyncPrepareRequest>): void {
  expect(request.module === 'sync' && request.phase === 'prepare' && request.direction === 'request', 'Invalid sync prepare request');
  if (request.payload.kind === 'analyze') {
    assertPairedBases(request.payload.input, 'Sync analyze input requires both bases or neither');
  } else {
    validateMaterialize(request.payload, request);
  }
}

function validateApplyDefinition(request: Readonly<SyncApplyRequest>): void {
  expect(validateProtocolValue('SyncApplyRequest', request), 'Invalid sync apply request');
  validateApplyRequest(request);
}

function validateVerifyDefinition(request: Readonly<SyncVerifyRequest>): void {
  expect(validateProtocolValue('SyncVerifyRequest', request), 'Invalid sync verify request');
  validateVerifyRequest(request);
}

export function parseSyncPrepareRequest(input: FrameInput): SyncPrepareRequest {
  const request = parseFrame<SyncPrepareRequest>(input, 'SyncPrepareRequest');
  validatePreparedRequest(request);
  return request;
}

export function parseSyncPrepareResponse(input: FrameInput, request?: SyncPrepareRequest): SyncPrepareResponse {
  const response = parseFrame<SyncPrepareResponse>(input, 'SyncPrepareResponse');
  if ('kind' in response.payload && response.payload.kind === 'comparison') {
    assertPairedBases(response.payload.representations, 'Sync comparison requires both bases or neither');
  }
  if ('plan' in response.payload) assertProposal(response.payload.plan, response);
  if (request) {
    expect(validateProtocolValue('SyncPrepareRequest', request), 'Invalid sync prepare request');
    validatePreparedRequest(request);
    assertCorrelation(request, response);
    const payload = response.payload;
    if (request.payload.kind === 'analyze') {
      expect(!('plan' in payload), 'Sync analyze prepare must not return a plan');
    } else {
      expect(!('kind' in payload && payload.kind === 'comparison'), 'Sync materialize prepare must not return a comparison');
    }
    const echo = 'plan' in payload ? payload.plan : payload;
    expect(echo.analysisID === request.payload.analysisID, 'Sync analysis ID mismatch');
    expect(echo.analysisGeneration === request.payload.analysisGeneration, 'Sync analysis generation mismatch');
    expect(echo.inputDigest === request.payload.inputDigest, 'Sync analysis input digest mismatch');
    if (request.payload.kind === 'materialize' && 'plan' in payload) {
      validateMaterialize(request.payload, request);
      assertProposalMatchesMaterialize(payload.plan, request.payload);
    }
  }
  return response;
}

export function parseSyncApplyRequest(input: FrameInput): SyncApplyRequest {
  const request = parseFrame<SyncApplyRequest>(input, 'SyncApplyRequest');
  validateApplyRequest(request);
  return request;
}

export function parseSyncApplyResponse(input: FrameInput, request?: SyncApplyRequest): SyncApplyResponse {
  const response = parseFrame<SyncApplyResponse>(input, 'SyncApplyResponse');
  const receipt = response.payload;
  if ('writeBinding' in receipt) {
    expect(receipt.writeBinding.childID === receipt.childID, 'Sync receipt binding mismatch');
  }
  assertReconciliation('reconciliation' in receipt ? receipt.reconciliation : undefined, response.operationID);
  if (request) {
    validateApplyDefinition(request);
    assertCorrelation(request, response);
    expect(receipt.childID === request.payload.child.childID, 'Sync receipt child mismatch');
    if ('writeBinding' in receipt) {
      assertBinding(receipt.writeBinding, receipt.childID, request.payload.child.planDigest);
    }
  }
  return response;
}

export function parseSyncVerifyRequest(input: FrameInput): SyncVerifyRequest {
  const request = parseFrame<SyncVerifyRequest>(input, 'SyncVerifyRequest');
  validateVerifyRequest(request);
  return request;
}

export function parseSyncVerifyResponse(input: FrameInput, request?: SyncVerifyRequest): SyncVerifyResponse {
  const response = parseFrame<SyncVerifyResponse>(input, 'SyncVerifyResponse');
  validateStandaloneFacts(response.payload.childFacts);
  if (request) {
    validateVerifyDefinition(request);
    assertCorrelation(request, response);
    assertVerifyResponseFacts(request, response.payload.childFacts);
  }
  return response;
}

export function createSyncPlanProposal(request: Readonly<SyncPrepareRequest>, details: SyncPlanProposalDetails): SyncPlanProposal {
  expect(validateProtocolValue('SyncPrepareRequest', request), 'Invalid sync prepare request');
  expect(
    request.module === 'sync' && request.phase === 'prepare' && request.direction === 'request' && request.payload.kind === 'materialize',
    'Sync plan proposal requires a materialize request'
  );
  const input = request.payload;
  validateMaterialize(input, request);
  requireFields(details, ['localCandidate', 'preparedContent', 'summary', 'losses', 'write', 'children'], 'sync plan details');
  const proposal = plain({
    ...input.planContext,
    analysisID: input.analysisID,
    analysisGeneration: input.analysisGeneration,
    inputDigest: input.inputDigest,
    comparisonDigest: input.comparisonDigest,
    resolutionID: input.resolution.resolutionID,
    resolutionDigest: input.resolutionDigest,
    effect: input.resolution.effect,
    localCandidate: details.localCandidate,
    preparedContent: details.preparedContent,
    summary: details.summary,
    losses: [...(details.losses ?? [])],
    ...(details.write === undefined ? {} : { write: details.write }),
    ...(details.children === undefined ? {} : { children: details.children.map(child => plain(child)) })
  }) as SyncPlanProposal;
  expect(validateProtocolValue('SyncPlanProposal', proposal), 'Invalid sync plan proposal');
  assertProposal(proposal, request);
  assertProposalMatchesMaterialize(proposal, input);
  return proposal;
}

export function createSyncChildReceipt(
  request: Readonly<SyncApplyRequest>,
  http: Readonly<Pick<HTTPResult, 'writeBinding'>>,
  outcome: SyncChildOutcome
): SyncChildReceipt {
  validateApplyDefinition(request);
  requireRecord(http, 'Invalid sync HTTP result');
  requireRecord(outcome, 'Invalid sync child outcome');
  const { child } = request.payload;
  const binding = http.writeBinding;
  if (binding !== undefined) {
    assertBinding(binding, child.childID, child.planDigest);
  }
  let receipt: Record<string, unknown>;
  if (outcome.fact === 'confirmed') {
    requireFields(outcome, ['fact', 'remoteID', 'writtenVersion', 'reconciliation', 'observationDigest'], 'sync child outcome');
    expect(binding !== undefined, 'Confirmed sync child receipt requires a host write binding');
    assertReconciliation(outcome.reconciliation, request.operationID);
    receipt = {
      childID: child.childID,
      writeBinding: binding,
      fact: 'confirmed',
      ...(outcome.remoteID === undefined ? {} : { remoteID: outcome.remoteID }),
      ...(outcome.writtenVersion === undefined ? {} : { writtenVersion: outcome.writtenVersion }),
      ...(outcome.reconciliation === undefined ? {} : { reconciliation: outcome.reconciliation }),
      ...(outcome.observationDigest === undefined ? {} : { observationDigest: outcome.observationDigest })
    };
  } else if (outcome.fact === 'unknown') {
    requireFields(outcome, ['fact', 'reconciliation', 'observationDigest'], 'sync child outcome');
    expect(binding !== undefined, 'Unknown sync child receipt requires a host write binding');
    assertReconciliation(outcome.reconciliation, request.operationID);
    receipt = {
      childID: child.childID,
      writeBinding: binding,
      fact: 'unknown',
      ...(outcome.reconciliation === undefined ? {} : { reconciliation: outcome.reconciliation }),
      ...(outcome.observationDigest === undefined ? {} : { observationDigest: outcome.observationDigest })
    };
  } else if (outcome.fact === 'not-written') {
    requireFields(outcome, ['fact', 'reason', 'reconciliation', 'observationDigest'], 'sync child outcome');
    if (binding === undefined) {
      expect(
        outcome.reconciliation === undefined && outcome.observationDigest === undefined,
        'Unclaimed sync child receipt cannot include reconciliation or observation digest'
      );
      expect(typeof outcome.reason === 'string' && outcome.reason.length > 0, 'Unclaimed sync child receipt requires a reason');
      receipt = { childID: child.childID, fact: 'not-written', reason: outcome.reason };
    } else {
      assertReconciliation(outcome.reconciliation, request.operationID);
      receipt = {
        childID: child.childID,
        writeBinding: binding,
        fact: 'not-written',
        ...(outcome.reason === undefined ? {} : { reason: outcome.reason }),
        ...(outcome.reconciliation === undefined ? {} : { reconciliation: outcome.reconciliation }),
        ...(outcome.observationDigest === undefined ? {} : { observationDigest: outcome.observationDigest })
      };
    }
  } else {
    throw new Error('Invalid sync child outcome');
  }
  const value = plain(receipt) as SyncChildReceipt;
  expect(validateProtocolValue('SyncChildReceipt', value), 'Invalid sync child receipt');
  return value;
}

export function createSyncVerifyResult(request: Readonly<SyncVerifyRequest>, observation: SyncVerifyObservation): SyncVerifyResult {
  validateVerifyDefinition(request);
  requireRecord(observation, 'Invalid sync verify observation');
  requireFields(observation, ['childFacts', 'currentTarget', 'remoteID', 'observedVersion', 'remoteSnapshot'], 'sync verify observation');
  expect(Array.isArray(observation.childFacts), 'Invalid sync verify observation');
  const result = plain({
    childFacts: observation.childFacts.map(fact => plain(fact)),
    currentTarget: observation.currentTarget,
    ...(observation.remoteID === undefined ? {} : { remoteID: observation.remoteID }),
    ...(observation.observedVersion === undefined ? {} : { observedVersion: observation.observedVersion }),
    ...(observation.remoteSnapshot === undefined ? {} : { remoteSnapshot: observation.remoteSnapshot })
  }) as SyncVerifyResult;
  expect(validateProtocolValue('SyncVerifyResult', result), 'Invalid sync verify result');
  assertVerifyResponseFacts(request, result.childFacts);
  return result;
}
