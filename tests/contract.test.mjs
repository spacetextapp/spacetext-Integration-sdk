import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { parseEnvelope } from '../dist/protocol-node.js';
import { defineIntegration } from '../dist/index.js';
const cases = JSON.parse(await readFile('fixtures/contract.json', 'utf8'));
for (const fixture of cases) test(fixture.name, () => {
  if (fixture.valid) assert.doesNotThrow(() => parseEnvelope(fixture.json));
  else assert.throws(() => parseEnvelope(fixture.json));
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
