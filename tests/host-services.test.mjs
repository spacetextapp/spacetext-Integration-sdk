import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import * as protocol from '../dist/protocol-node.js';
import { defineIntegration } from '../dist/index.js';
const cases = JSON.parse(await readFile('fixtures/host-services.json', 'utf8'));
for (const fixture of cases) test(`host service ${fixture.name}`, () => {
  const parse = fixture.kind === 'response' ? protocol.parseHostServiceResponse : protocol.parseHostServiceRequest;
  assert.equal(typeof parse, 'function');
  if (fixture.valid) assert.doesNotThrow(() => parse(fixture.json));
  else assert.throws(() => parse(fixture.json));
  assert.throws(() => protocol.parseEnvelope(fixture.json));
});
test('default author services hide transport, chunking and Unicode encoding', async () => {
  const data = '你好𠀀'.repeat(5000);
  let saved = '', calls = 0;
  const integration = defineIntegration({
    declaration: { id:'example.service', packageVersion:'1', mappingVersion:'1', hostAPIVersion:'1', contentTypes:['text/plain'], authentication:'none', networkOrigins:[] },
    modules: { publish: {
      async prepare(request, services) { return services.content.save(data, 'revision-1'); },
      async apply() {}, async verify() {},
    } },
  });
  const reference = { handle:'saved', digest:'digest', revision:'revision-1' };
  const result = await integration.modules.publish.prepare({}, { async request(frame) {
    calls++;
    assert.equal('runID' in frame, false);
    if (frame.service === 'content.begin') { assert.equal(frame.length, Buffer.byteLength(data)); return { status:'ok',service:frame.service,uploadID:'upload' }; }
    if (frame.service === 'content.append') {
      const bytes = Buffer.from(frame.bytes,'base64');
      assert.ok(bytes.length <= 32768);
      assert.equal(frame.offset, Buffer.byteLength(saved, 'latin1'));
      saved += bytes.toString('latin1');
      return { status:'ok',service:frame.service };
    }
    assert.equal(frame.service,'content.commit');
    return { status:'ok',service:frame.service,reference };
  } });
  assert.deepEqual(result, reference);
  assert.equal(Buffer.from(saved,'latin1').toString('utf8'),data);
  assert.ok(calls > 3);
});

test('service frames and content totals are bounded before allocation', async () => {
  assert.throws(() => protocol.parseHostServiceRequest(' '.repeat(65537)), /byte limit/);
  assert.throws(() => protocol.parseHostServiceResponse(JSON.stringify({ status:'ok',service:'content.readRange',bytes:'',totalBytes:1048577 })));
  const stages = JSON.parse(await readFile('fixtures/contract.json','utf8'));
  for (const fixture of stages.filter(f => f.valid)) {
    assert.throws(() => protocol.parseHostServiceRequest(fixture.json));
    assert.throws(() => protocol.parseHostServiceResponse(fixture.json));
  }
});

test('large strict codecs preserve BOM, mixed Unicode and canonical bytes', async () => {
  const { encodeUTF8, decodeUTF8, encodeBase64, decodeBase64 } = await import('../dist/host-services.js');
  const text = '\ufeff' + 'fixed 测试\r\n'.repeat(6000) + '𠀀';
  const bytes = encodeUTF8(text);
  assert.deepEqual(Buffer.from(bytes), Buffer.from(text,'utf8'));
  assert.equal(decodeUTF8(bytes),text);
  for (let offset = 0; offset < bytes.length; offset += 32768) {
    const chunk = bytes.subarray(offset,offset+32768);
    assert.equal(encodeBase64(chunk),Buffer.from(chunk).toString('base64'));
    assert.deepEqual(decodeBase64(encodeBase64(chunk)),chunk);
  }
  for (const value of ['\ud800','\udc00','a\ud800b']) assert.throws(() => encodeUTF8(value));
  for (const value of [[0xc0,0x80],[0xed,0xa0,0x80],[0xf4,0x90,0x80,0x80],[0xe2,0x82]]) assert.throws(() => decodeUTF8(new Uint8Array(value)));
});
