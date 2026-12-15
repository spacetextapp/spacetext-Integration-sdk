import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { parseEnvelope, parseHostServiceRequest, parseHostServiceResponse } from '../dist/protocol-node.js';
import { decodeUTF8, encodeUTF8 } from '../dist/host-services.js';
const fixtures = JSON.parse(await readFile('fixtures/wire-bytes.json', 'utf8'));
for (const fixture of fixtures) test(`raw wire ${fixture.name}`, () => {
  const parse = fixture.kind.startsWith('stage-') ? parseEnvelope : fixture.kind === 'service-request' ? parseHostServiceRequest : parseHostServiceResponse;
  // 直接交付原始字节，不能先用会替换非法 UTF8 的 Node 字符串转换。
  const bytes = new Uint8Array(Buffer.from(fixture.bytesBase64, 'base64'));
  if (fixture.valid) assert.doesNotThrow(() => parse(bytes));
  else assert.throws(() => parse(bytes));
});
test('document UTF8 codec retains its own leading BOM and Unicode', () => {
  const text = '\ufeff正文𠀀\r\n';
  assert.equal(decodeUTF8(encodeUTF8(text)), text);
});
