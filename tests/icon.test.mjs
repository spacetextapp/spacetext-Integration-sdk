import test from 'node:test';
import assert from 'node:assert/strict';
import { PNG } from 'pngjs';
import crc32 from 'buffer-crc32';
import { validateIcon } from '../cli/icon.mjs';
const png = PNG.sync.write({ width:1,height:1,data:Buffer.from([255,0,0,255]) });
const signature = png.subarray(0,8);
const chunks = [];
for (let offset = 8; offset < png.length;) {
  const end = offset + png.readUInt32BE(offset) + 12;
  chunks.push(png.subarray(offset,end)); offset = end;
}
const header = chunks.find(chunk => chunk.toString('ascii',4,8) === 'IHDR');
const data = Buffer.concat(chunks.filter(chunk => chunk.toString('ascii',4,8) === 'IDAT').map(chunk => chunk.subarray(8,-4)));
const end = chunks.find(chunk => chunk.toString('ascii',4,8) === 'IEND');
function chunk(type, data = Buffer.alloc(0)) {
  const result = Buffer.alloc(data.length + 12);
  result.writeUInt32BE(data.length); result.write(type,4,'ascii'); data.copy(result,8);
  result.writeUInt32BE(crc32.unsigned(result.subarray(4,-4)),result.length - 4);
  return result;
}
const idat = chunk('IDAT',data);
test('static RGBA PNG remains supported', () => assert.doesNotThrow(() => validateIcon(png)));
for (const [name, parts] of [
  ['duplicate header',[header,header,idat,end]],
  ['missing header',[idat,end]],
  ['missing image data',[header,end]],
  ['missing end',[header,idat]],
  ['duplicate end',[header,idat,end,end]],
  ['trailing bytes',[header,idat,end,Buffer.from([0])]],
  ['noncontiguous image data',[header,chunk('IDAT',data.subarray(0,1)),chunk('tEXt',Buffer.from('key\0value')),chunk('IDAT',data.subarray(1)),end]],
  ['palette after data',[header,idat,chunk('PLTE',Buffer.from([0,0,0])),end]],
  ['alpha transparency override',[header,chunk('tRNS',Buffer.from([0])),idat,end]],
  ['unknown critical chunk',[header,chunk('ABCD'),idat,end]],
  ['animation control',[header,chunk('acTL',Buffer.alloc(8)),idat,end]],
  ['invalid reserved chunk bit',[header,chunk('tExt'),idat,end]],
  ['truncated payload',[header,idat.subarray(0,-1),end]],
]) test(`PNG structure rejects ${name}`, () => assert.throws(() => validateIcon(Buffer.concat([signature,...parts])),/PNG/));
test('ancillary chunk CRC is checked before decode', () => {
  const invalid = chunk('tEXt',Buffer.from('key\0value')); invalid[invalid.length - 1] ^= 1;
  assert.throws(() => validateIcon(Buffer.concat([signature,header,invalid,idat,end])),/CRC/);
});
