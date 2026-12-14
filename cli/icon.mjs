import { PNG } from 'pngjs';
import crc32 from 'buffer-crc32';
import { inflateSync } from 'node:zlib';
export function validateIcon(icon) {
  const invalid = () => { throw new Error('Invalid PNG icon structure, dimensions or CRC'); };
  if (icon.length < 45 || icon.length > 262144 || !icon.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]))) invalid();
  let offset = 8, width, height, depth, color, interlace, palette = 0, dataBytes = 0, ended = false, dataEnded = false;
  const seen = new Set();
  const compressed = [];
  while (offset < icon.length) {
    if (icon.length - offset < 12) invalid();
    const length = icon.readUInt32BE(offset), end = offset + 12 + length;
    const type = icon.toString('latin1',offset + 4,offset + 8);
    if (end > icon.length || !/^[A-Za-z]{2}[A-Z][A-Za-z]$/.test(type) || ended) invalid();
    if (crc32.unsigned(icon.subarray(offset + 4,end - 4)) !== icon.readUInt32BE(end - 4)) invalid();
    if (offset === 8 && type !== 'IHDR') invalid();
    if (type === 'IHDR') {
      if (offset !== 8 || seen.has(type) || length !== 13) invalid();
      width = icon.readUInt32BE(offset + 8); height = icon.readUInt32BE(offset + 12);
      depth = icon[offset + 16]; color = icon[offset + 17]; interlace = icon[offset + 20];
      const depths = { 0:[1,2,4,8,16], 2:[8,16], 3:[1,2,4,8], 4:[8,16], 6:[8,16] };
      if (!width || !height || width > 1024 || height > 1024 || !depths[color]?.includes(depth) || icon[offset + 18] !== 0 || icon[offset + 19] !== 0 || icon[offset + 20] > 1) invalid();
    } else if (type === 'PLTE') {
      if (seen.has(type) || seen.has('IDAT') || seen.has('tRNS') || [0,4].includes(color) || !length || length % 3 || length > 768) invalid();
      palette = length / 3;
      if (color === 3 && palette > 2 ** depth) invalid();
    } else if (type === 'IDAT') {
      if (dataEnded || color === 3 && !palette) invalid();
      dataBytes += length;
      compressed.push(icon.subarray(offset + 8,end - 4));
    } else if (type === 'IEND') {
      if (length || !seen.has('IDAT') || !dataBytes || end !== icon.length) invalid();
      ended = true;
    } else {
      if (type[0] === type[0].toUpperCase() || ['acTL','fcTL','fdAT'].includes(type)) invalid();
      if (type === 'tRNS' && (seen.has(type) || seen.has('IDAT') || color === 3 && (!palette || !length || length > palette) || color === 0 && length !== 2 || color === 2 && length !== 6 || [4,6].includes(color))) invalid();
      if (type === 'gAMA' && (seen.has(type) || seen.has('PLTE') || seen.has('IDAT') || length !== 4 || !icon.readUInt32BE(offset + 8))) invalid();
    }
    if (seen.has('IDAT') && type !== 'IDAT') dataEnded = true;
    seen.add(type);
    offset = end;
  }
  if (!ended) invalid();
  const channels = { 0:1, 2:3, 3:1, 4:2, 6:4 }[color];
  const passes = interlace ? [[0,0,8,8],[4,0,8,8],[0,4,4,8],[2,0,4,4],[0,2,2,4],[1,0,2,2],[0,1,1,2]] : [[0,0,1,1]];
  let expectedBytes = 0;
  for (const [x,y,stepX,stepY] of passes) {
    const columns = Math.max(0,Math.ceil((width - x) / stepX));
    const rows = Math.max(0,Math.ceil((height - y) / stepY));
    if (columns && rows) expectedBytes += (1 + Math.ceil(columns * channels * depth / 8)) * rows;
  }
  try {
    if (inflateSync(Buffer.concat(compressed), { maxOutputLength: expectedBytes }).length !== expectedBytes) invalid();
  } catch { throw new Error('Invalid PNG icon scanline length or compressed data'); }
  let decoded;
  try { decoded = PNG.sync.read(icon, { checkCRC: true }); } catch { invalid(); }
  if (decoded.width !== width || decoded.height !== height || decoded.data.length !== width * height * 4) invalid();
}
