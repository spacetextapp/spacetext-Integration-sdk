import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { parseEnvelope } from '../dist/protocol-node.js';
import { defineIntegration } from '../dist/index.js';
const cases = JSON.parse(await readFile('fixtures/contract.json', 'utf8'));
const envelope = name => parseEnvelope(cases.find(fixture => fixture.name === name).json);
for (const fixture of cases) test(fixture.name, () => {
  if (fixture.valid) assert.doesNotThrow(() => parseEnvelope(fixture.json));
  else assert.throws(() => parseEnvelope(fixture.json));
});
test('sync prepare binds the resolution and native plan context', () => {
  const analyzed = envelope('sync-prepare-analyze-request');
  const materialized = envelope('sync-prepare-materialize-request').payload;
  assert.equal(analyzed.module, 'sync');
  assert.equal(analyzed.phase, 'prepare');
  assert.equal(analyzed.payload.kind, 'analyze');
  assert.equal(analyzed.payload.input.local.kind, 'file');
  assert.equal(materialized.kind, 'materialize');
  assert.equal(materialized.resolution.kind, 'local');
  assert.equal(materialized.resolutionDigest, 'c'.repeat(64));
  assert.equal(materialized.planContext.planID, 'plan-1');
  assert.equal(materialized.planContext.packageDigest, 'e'.repeat(64));
  assert.equal(materialized.planContext.installationID, 'installation-1');
  assert.equal(materialized.planContext.installationEpoch, 'epoch-1');
  assert.equal(materialized.planContext.installationGeneration, 1);
  assert.equal(materialized.planContext.bindingID, 'binding-1');
  assert.equal(materialized.planContext.targetID, 'target-1');
  assert.equal(materialized.planContext.remotePrecondition.kind, 'version');
  assert.equal(materialized.planContext.destinations[0].origin, 'https://example.test');
});
test('sync prepare results without a plan echo the accepted analysis identity', () => {
  for (const name of ['sync-prepare-no-change-response', 'sync-prepare-blocked-response']) {
    const payload = envelope(name).payload;
    assert.equal(payload.analysisID, 'analysis-1');
    assert.equal(payload.analysisGeneration, 1);
    assert.equal(payload.inputDigest, 'a'.repeat(64));
  }
});
test('sync plans keep write and proposal children distinct from assigned apply children', () => {
  const written = envelope('sync-prepare-plan-write-response').payload.plan;
  const proposed = envelope('sync-prepare-plan-children-response').payload.plan;
  const local = envelope('sync-prepare-plan-local-response').payload.plan;
  const applied = envelope('sync-apply-request').payload;
  assert.equal(written.write.method, 'PUT');
  assert.equal(written.write.precondition.version.kind, 'fixed');
  assert.equal(written.children, undefined);
  assert.equal(proposed.write, undefined);
  assert.equal('childID' in proposed.children[0], false);
  assert.equal(local.effect, 'local');
  assert.equal(local.write, undefined);
  assert.equal(local.children, undefined);
  assert.equal(applied.plan.children[0].childID, 'child-1');
  assert.equal(applied.child.childID, 'child-1');
  assert.equal(applied.child.planDigest, 'f'.repeat(64));
  assert.equal(applied.child.target.kind, 'fixed');
  assert.equal(applied.child.precondition.version.kind, 'fixed');
  assert.deepEqual(applied.child.parentReceiptDigests, []);
  assert.equal('parameterDigest' in applied.child, false);
});
test('sync apply receipts require a write binding for claimed outcomes', () => {
  const confirmed = envelope('sync-apply-response').payload;
  const unknown = envelope('sync-apply-response-unknown').payload;
  const unclaimed = envelope('sync-apply-response-not-written-unclaimed').payload;
  const claimed = envelope('sync-apply-response-not-written-claimed-minimal').payload;
  const claimedWithReason = envelope('sync-apply-response-not-written-claimed').payload;
  assert.equal(confirmed.fact, 'confirmed');
  assert.equal(confirmed.writeBinding.bindingID, 'binding-1');
  assert.equal(confirmed.writeBinding.planDigest, 'f'.repeat(64));
  assert.equal(unknown.fact, 'unknown');
  assert.equal(unknown.writeBinding.childID, 'child-1');
  assert.equal(unknown.reconciliation.token, 'token-1');
  assert.equal(unclaimed.fact, 'not-written');
  assert.equal(unclaimed.reason, 'Write not claimed');
  assert.equal('writeBinding' in unclaimed, false);
  assert.equal(claimed.fact, 'not-written');
  assert.equal(claimed.writeBinding.bindingID, 'binding-1');
  assert.equal('reason' in claimed, false);
  assert.equal(claimedWithReason.reason, 'Version mismatch');
});
test('sync verify child facts attach send digests only to claimed items', () => {
  const verified = envelope('sync-verify-request').payload;
  const confirmed = envelope('sync-verify-response').payload.childFacts[0];
  const unclaimed = envelope('sync-verify-response-unclaimed-facts').payload.childFacts;
  const claimed = envelope('sync-verify-response-claimed-not-written').payload.childFacts[0];
  assert.equal(verified.plan.children[0].childID, 'child-1');
  assert.equal(verified.childFacts[0].writeBinding.bindingID, 'binding-1');
  assert.equal(verified.localSave, 'saved');
  assert.equal(confirmed.fact, 'confirmed');
  assert.equal(confirmed.parameterDigest, 'd'.repeat(64));
  assert.equal(confirmed.writeBinding.planDigest, 'f'.repeat(64));
  assert.equal(unclaimed[0].fact, 'not-started');
  assert.equal('parameterDigest' in unclaimed[0], false);
  assert.equal('writeBinding' in unclaimed[0], false);
  assert.equal(unclaimed[1].fact, 'not-written');
  assert.equal('parameterDigest' in unclaimed[1], false);
  assert.equal(claimed.fact, 'not-written');
  assert.equal(claimed.parameterDigest, 'd'.repeat(64));
  assert.equal(claimed.writeBinding.bindingID, 'binding-1');
});
const declaration = { id: 'example.platform', packageVersion: '0.0.0-preview.1', mappingVersion: '1', hostAPIVersion: '1', contentTypes: ['text/plain'], authentication: 'none', networkOrigins: ['https://example.test'] };
const module = { prepare() {}, apply() {}, verify() {} };
test('capabilities come exclusively from complete modules', () => {
  const integration = defineIntegration({ declaration, modules: { publish: module } });
  assert.deepEqual(integration.capabilities, ['publish']);
  assert.ok(Object.isFrozen(integration.modules.publish));
  assert.throws(() => defineIntegration({ declaration, modules: { sync: { prepare() {} } } }));
  assert.throws(() => defineIntegration({ declaration, modules: { delete: module } }));
  assert.throws(() => defineIntegration({ declaration: { ...declaration, credentials: 'secret' }, modules: { publish: module } }));
  assert.throws(() => defineIntegration({ declaration, modules: { publish: module }, ui: {} }));
});
test('module snapshots require own enumerable data functions', () => {
  class InheritedModule { prepare() {} apply() {} verify() {} }
  for (const invalid of [new InheritedModule(), Object.create(module), Object.defineProperty({ ...module }, 'prepare', { enumerable: false })]) {
    assert.throws(() => defineIntegration({ declaration, modules: { publish: invalid } }));
  }
  let getterReads = 0;
  const accessor = { ...module, get prepare() { getterReads++; return module.prepare; } };
  assert.throws(() => defineIntegration({ declaration, modules: { publish: accessor } }));
  assert.equal(getterReads, 0);
  const own = { ...module };
  const integration = defineIntegration({ declaration, modules: { publish: own } });
  const captured = own.prepare;
  own.prepare = () => { throw new Error('Changed after definition'); };
  assert.notEqual(integration.modules.publish.prepare, captured);
  assert.equal(integration.modules.publish.prepare({}, { request:async () => ({ status:'ok',service:'checkCancelled' }) }),undefined);
});
