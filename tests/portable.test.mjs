import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
test('real single-script bundle assembles without Node or URL globals', async () => {
  const bundle = await readFile('dist/reference.iife.js','utf8');
  const context = vm.createContext({});
  const result = await vm.runInContext(`${bundle}\nSDKReference.run()`, context);
  assert.deepEqual(JSON.parse(result), JSON.parse(await readFile('fixtures/runtime-expected.json','utf8')));
});
