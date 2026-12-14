import test from 'node:test';
import assert from 'node:assert/strict';
import { deflateSync } from 'node:zlib';
import crc32 from 'buffer-crc32';
import { PNG } from 'pngjs';
import { validateIcon } from '../cli/icon.mjs';
function chunk(type, bytes) {
  const output = Buffer.alloc(bytes.length + 12);
  output.writeUInt32BE(bytes.length); output.write(type,4,'ascii'); bytes.copy(output,8);
  output.writeUInt32BE(crc32.unsigned(output.subarray(4,-4)),output.length - 4);
  return output;
}
function fixture({ width=1,height=1,depth=8,color=6,interlace=0,bytes }) {
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width); header.writeUInt32BE(height,4);
  header[8]=depth; header[9]=color; header[12]=interlace;
  return Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]),chunk('IHDR',header),...(color === 3 ? [chunk('PLTE',Buffer.alloc(3))] : []),chunk('IDAT',deflateSync(Buffer.alloc(bytes))),chunk('IEND',Buffer.alloc(0))]);
}
for (const interlace of [0,1]) {
  test(`finite oversized IDAT rejected before decoder, interlace=${interlace}`, () => {
    const icon = fixture({ interlace,bytes:6 });
    let decoderCalls = 0;
    const original = PNG.sync.read;
    PNG.sync.read = (...args) => { decoderCalls++; return original(...args); };
    try { assert.throws(() => validateIcon(icon),/PNG/); assert.equal(decoderCalls,0); }
    finally { PNG.sync.read = original; }
  });
  test(`short IDAT rejected before decoder, interlace=${interlace}`, () => {
    const icon = fixture({ interlace,bytes:4 });
    let decoderCalls = 0;
    const original = PNG.sync.read;
    PNG.sync.read = (...args) => { decoderCalls++; return original(...args); };
    try { assert.throws(() => validateIcon(icon),/PNG/); assert.equal(decoderCalls,0); }
    finally { PNG.sync.read = original; }
  });
}
test('valid 5x5 Adam7 covers all seven passes with 111 scanline bytes', () => assert.doesNotThrow(() => validateIcon(fixture({ width:5,height:5,interlace:1,bytes:111 }))));
test('valid 5x5 noninterlaced has 105 scanline bytes', () => assert.doesNotThrow(() => validateIcon(fixture({ width:5,height:5,bytes:105 }))));
for (const [color,depth,bytes] of [[0,1,2],[0,16,3],[2,8,4],[2,16,7],[3,1,2],[4,16,5],[6,16,9]]) {
  for (const interlace of [0,1]) test(`valid color=${color}, depth=${depth}, interlace=${interlace}`, () => assert.doesNotThrow(() => validateIcon(fixture({ color,depth,interlace,bytes }))));
}
