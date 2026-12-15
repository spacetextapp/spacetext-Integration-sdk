import test from 'node:test';
import assert from 'node:assert/strict';
import { run } from '../examples/runtime-reference.mjs';
import { integration } from '../examples/single-target.mjs';
test('formal helpers preserve fixed content, independent verification and lost-receipt recovery', async () => {
  const result = JSON.parse(await run());
  assert.equal(result.preparedWrites,0);
  assert.equal(result.receipt,'unknown');
  assert.equal(result.originalOperation,'confirmed');
  assert.equal(result.currentTarget,'matches-plan');
  assert.equal(result.lostReceiptOriginal,'confirmed');
  assert.equal(result.lostReceiptLookups,1);
  assert.equal(result.laterOriginal,'confirmed');
  assert.equal(result.laterCurrent,'changed');
  assert.equal(result.readbackContent,'fixed content');
  assert.equal(result.writes,1);
});
test('verification rejects operation mismatch before service dispatch', async () => {
  let calls = 0;
  await assert.rejects(integration.modules.publish.verify({ operationID:'one',payload:{ plan:{ operationID:'two' } } },{ async request() { calls++; } }),/Operation identity mismatch/);
  assert.equal(calls,0);
});
