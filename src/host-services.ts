import { wireLimits } from './wire-limits.generated.js';
import type { ContentHandle, WriteBinding } from './protocol.generated.js';
import type { HostServiceRequest, HostServiceResponse } from './service-types.generated.js';
import { serviceSchema } from './service-schema.generated.js';

const maximumContentBytes = 1048576;
const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const base64Values = new Int16Array(128).fill(-1);
for (let i = 0; i < alphabet.length; i++) base64Values[alphabet.charCodeAt(i)] = i;
function validateBase64(text: string): number {
  if (text.length > 43692 || text.length % 4 !== 0 || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/][AQgw]==|[A-Za-z0-9+/]{2}[AEIMQUYcgkosw048]=)?$/.test(text)) throw new Error('Invalid base64');
  const length = text.length / 4 * 3 - (text.endsWith('==') ? 2 : text.endsWith('=') ? 1 : 0);
  if (length > 32768) throw new Error('Chunk limit');
  return length;
}
export function encodeBase64(bytes: Uint8Array): string {
  const pieces: string[] = [];
  let characters: number[] = [];
  for (let i = 0; i < bytes.length; i += 3) {
    const a = bytes[i]!, b = bytes[i + 1], c = bytes[i + 2];
    characters.push(alphabet.charCodeAt(a >> 2), alphabet.charCodeAt(((a & 3) << 4) | ((b ?? 0) >> 4)));
    characters.push(b === undefined ? 61 : alphabet.charCodeAt(((b & 15) << 2) | ((c ?? 0) >> 6)));
    characters.push(c === undefined ? 61 : alphabet.charCodeAt(c & 63));
    if (characters.length === 4096) { pieces.push(String.fromCharCode(...characters)); characters = []; }
  }
  if (characters.length) pieces.push(String.fromCharCode(...characters));
  return pieces.join('');
}
export function decodeBase64(text: string): Uint8Array {
  const output = new Uint8Array(validateBase64(text));
  let offset = 0;
  for (let i = 0; i < text.length; i += 4) {
    const value = (base64Values[text.charCodeAt(i)]! << 18) | (base64Values[text.charCodeAt(i + 1)]! << 12)
      | (Math.max(0, base64Values[text.charCodeAt(i + 2)]!) << 6) | Math.max(0, base64Values[text.charCodeAt(i + 3)]!);
    if (offset < output.length) output[offset++] = (value >> 16) & 255;
    if (offset < output.length) output[offset++] = (value >> 8) & 255;
    if (offset < output.length) output[offset++] = value & 255;
  }
  return output;
}
function inspectUTF8(text: string, maximum: number): number {
  if (text.length > maximum) throw new Error('UTF-8 byte limit');
  if (/^[\x00-\x7f]*$/.test(text)) return text.length;
  let length = 0;
  for (let index = 0; index < text.length; index++) {
    const unit = text.charCodeAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      const next = text.charCodeAt(++index);
      if (!(next >= 0xdc00 && next <= 0xdfff)) throw new Error('Unpaired Unicode surrogate');
      length += 4;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) throw new Error('Unpaired Unicode surrogate');
    else length += unit < 128 ? 1 : unit < 2048 ? 2 : 3;
    if (length > maximum) throw new Error('UTF-8 byte limit');
  }
  return length;
}
function scalarCountWithin(text: string, minimum: number, maximum: number): boolean {
  if (text.length < minimum) return false;
  if (/^[\x00-\x7f]*$/.test(text)) return text.length <= maximum;
  let count = 0;
  for (let index = 0; index < text.length; index++) {
    const unit = text.charCodeAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      const next = text.charCodeAt(++index);
      if (!(next >= 0xdc00 && next <= 0xdfff)) throw new Error('Unpaired Unicode surrogate');
    } else if (unit >= 0xdc00 && unit <= 0xdfff) throw new Error('Unpaired Unicode surrogate');
    if (++count > maximum) return false;
  }
  return count >= minimum;
}
export function encodeUTF8(text: string): Uint8Array {
  const bytes = new Uint8Array(inspectUTF8(text, maximumContentBytes));
  let offset = 0;
  for (let index = 0; index < text.length; index++) {
    let n = text.charCodeAt(index);
    if (n >= 0xd800 && n <= 0xdbff) n = 0x10000 + ((n - 0xd800) << 10) + text.charCodeAt(++index) - 0xdc00;
    if (n < 128) bytes[offset++] = n;
    else if (n < 2048) { bytes[offset++] = 192 | (n >> 6); bytes[offset++] = 128 | (n & 63); }
    else if (n < 65536) { bytes[offset++] = 224 | (n >> 12); bytes[offset++] = 128 | ((n >> 6) & 63); bytes[offset++] = 128 | (n & 63); }
    else { bytes[offset++] = 240 | (n >> 18); bytes[offset++] = 128 | ((n >> 12) & 63); bytes[offset++] = 128 | ((n >> 6) & 63); bytes[offset++] = 128 | (n & 63); }
  }
  return bytes;
}
export function decodeUTF8(bytes: Uint8Array): string {
  const pieces: string[] = [];
  let units: number[] = [];
  for (let i = 0; i < bytes.length;) {
    const first = bytes[i++]!;
    let n: number, count: number, minimum: number;
    if (first < 128) { n = first; count = 0; minimum = 0; }
    else if (first >= 194 && first <= 223) { n = first & 31; count = 1; minimum = 128; }
    else if (first >= 224 && first <= 239) { n = first & 15; count = 2; minimum = 2048; }
    else if (first >= 240 && first <= 244) { n = first & 7; count = 3; minimum = 65536; }
    else throw new Error('Invalid UTF-8');
    for (let j = 0; j < count; j++) { const next = bytes[i++]; if (next === undefined || (next & 192) !== 128) throw new Error('Invalid UTF-8'); n = (n << 6) | (next & 63); }
    if (n < minimum || n > 0x10ffff || (n >= 0xd800 && n <= 0xdfff)) throw new Error('Invalid UTF-8');
    if (n < 65536) units.push(n);
    else { n -= 0x10000; units.push(0xd800 | (n >> 10), 0xdc00 | (n & 1023)); }
    if (units.length >= 1024) { pieces.push(String.fromCharCode(...units)); units = []; }
  }
  if (units.length) pieces.push(String.fromCharCode(...units));
  return pieces.join('');
}

type Node = { $ref?: string; oneOf?: Node[]; type?: string; properties?: Record<string, Node>; required?: string[]; additionalProperties?: false; const?: string; enum?: string[]; minimum?: number; maximum?: number; minLength?: number; maxLength?: number; items?: Node; maxItems?: number };
const definitions = serviceSchema.$defs as unknown as Record<string, Node>;
function validate(node: Node, value: unknown, depth = 0): boolean {
  if (depth > 16) return false;
  if (node.$ref) return validate(definitions[node.$ref.slice(8)]!, value, depth + 1);
  if (node.oneOf) return node.oneOf.filter(child => validate(child, value, depth + 1)).length === 1;
  if (node.const !== undefined) return value === node.const;
  if (node.type === 'object') {
    if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
    const object = value as Record<string, unknown>;
    return Object.keys(object).every(key => Object.hasOwn(node.properties!, key)) && node.required!.every(key => Object.hasOwn(object, key)) && Object.entries(object).every(([key, child]) => validate(node.properties![key]!, child, depth + 1));
  }
  if (node.type === 'array') return Array.isArray(value) && value.length <= node.maxItems! && value.every(child => validate(node.items!, child, depth + 1));
  if (node.type === 'boolean') return typeof value === 'boolean';
  if (node.type === 'integer') return typeof value === 'number' && Number.isSafeInteger(value) && value >= node.minimum! && value <= node.maximum!;
  if (typeof value !== 'string') return false;
  return node.enum ? node.enum.includes(value) : scalarCountWithin(value, node.minLength!, node.maxLength!);
}
export function validateProtocolValue(definition: string, value: unknown): boolean {
  return Object.hasOwn(definitions, definition) && validate(definitions[definition]!, value);
}
// Wire byte rules do not decode documents; documents keep their own BOM and legal NUL bytes.
export function decodeWireUTF8(input: string | Uint8Array): string {
  if (typeof input === 'string') {
    inspectUTF8(input, wireLimits.maxBytes);
    if (input.charCodeAt(0) === 0xfeff || input.includes('\u0000')) throw new Error('Invalid wire UTF-8');
    return input;
  }
  if (!(input instanceof Uint8Array)) throw new Error('Invalid wire input');
  if (input.length > wireLimits.maxBytes) throw new Error('UTF-8 byte limit');
  if (input.includes(0) || (input[0] === 0xef && input[1] === 0xbb && input[2] === 0xbf)) throw new Error('Invalid wire UTF-8');
  return decodeUTF8(input);
}

function parse<T>(json: string | Uint8Array, definition: string): T {
  const value = JSON.parse(decodeWireUTF8(json));
  if (!validate(definitions[definition]!, value)) throw new Error('Invalid host service frame');
  if (typeof value.bytes === 'string') validateBase64(value.bytes);
  return value as T;
}
export function parseHostServiceRequest(json: string | Uint8Array): HostServiceRequest { return parse(json, 'HostServiceRequest'); }
export function parseHostServiceResponse(json: string | Uint8Array): HostServiceResponse { return parse(json, 'HostServiceResponse'); }

export interface HTTPInput { childID?: string; url: string; method: 'GET' | 'HEAD' | 'POST' | 'PUT' | 'PATCH' | 'DELETE'; headers?: Record<string, string>; body?: ContentHandle }
export interface HTTPResult { result: 'response' | 'rejected' | 'cancelled' | 'timedOut' | 'failed'; sendState: 'notStarted' | 'possiblySent'; httpStatus?: number; headers: Record<string, string>; body?: ContentHandle; writeBinding?: WriteBinding }
export interface HostServices {
  content: {
    readRange(reference: ContentHandle, offset: number, length: number): Promise<{ bytes: Uint8Array; totalBytes: number }>;
    read(reference: ContentHandle): Promise<Uint8Array>;
    readText(reference: ContentHandle): Promise<string>;
    save(bytes: Uint8Array | string, revision: string, options?: { source: ContentHandle }): Promise<ContentHandle>;
  };
  http(input: HTTPInput): Promise<HTTPResult>;
  checkCancelled(): Promise<void>;
}
interface Bridge { request(frame: unknown): Promise<unknown> }
export function createHostServices(bridge: Bridge): HostServices {
  async function call(frame: HostServiceRequest): Promise<Record<string, unknown>> {
    parseHostServiceRequest(JSON.stringify(frame));
    const response = parseHostServiceResponse(JSON.stringify(await bridge.request(frame)));
    if (response.status === 'error') throw new Error(response.code);
    if (response.service !== frame.service) throw new Error('Service identity mismatch');
    return response as unknown as Record<string, unknown>;
  }
  const content = {
    async readRange(reference: ContentHandle, offset: number, length: number) {
      const result = await call({ service:'content.readRange', reference, offset, length });
      return { bytes:decodeBase64(result.bytes as string), totalBytes:result.totalBytes as number };
    },
    async read(reference: ContentHandle) {
      const first = await content.readRange(reference, 0, 32768);
      if (first.bytes.length !== Math.min(32768, first.totalBytes)) throw new Error('Incomplete content');
      if (!Number.isSafeInteger(first.totalBytes) || first.totalBytes < 0 || first.totalBytes > maximumContentBytes) throw new Error('Content limit');
      const output = new Uint8Array(first.totalBytes);
      output.set(first.bytes);
      for (let offset = first.bytes.length; offset < output.length;) {
        const next = await content.readRange(reference, offset, Math.min(32768, output.length - offset));
        if (next.totalBytes !== output.length || !next.bytes.length || next.bytes.length > output.length - offset) throw new Error('Incomplete content');
        output.set(next.bytes, offset); offset += next.bytes.length;
      }
      return output;
    },
    async readText(reference: ContentHandle) { return decodeUTF8(await content.read(reference)); },
    async save(input: Uint8Array | string, revision: string, options?: { source: ContentHandle }) {
      const bytes = typeof input === 'string' ? encodeUTF8(input) : input;
      if (bytes.length > maximumContentBytes) throw new Error('Content limit');
      const started = await call({ service:'content.begin', length:bytes.length, revision, ...(options ? { source:options.source } : {}) });
      const uploadID = started.uploadID as string;
      for (let offset = 0; offset < bytes.length; offset += 32768) await call({ service:'content.append', uploadID, offset, bytes:encodeBase64(bytes.subarray(offset, offset + 32768)) });
      return (await call({ service:'content.commit', uploadID })).reference as ContentHandle;
    },
  };
  return Object.freeze({ content:Object.freeze(content), async checkCancelled() { await call({ service:'checkCancelled' }); }, async http(input: HTTPInput): Promise<HTTPResult> {
    const request = { service:'http' as const, ...(input.childID ? { childID:input.childID } : {}), url:input.url, method:input.method, headers:Object.entries(input.headers ?? {}).map(([name,value]) => ({ name,value })), ...(input.body ? { body:input.body } : {}) };
    const result = await call(request);
    const headers = Object.fromEntries((result.headers as { name:string; value:string }[]).map(header => [header.name,header.value]));
    return { result:result.result as HTTPResult['result'], sendState:result.sendState as HTTPResult['sendState'], headers, ...(result.httpStatus === undefined ? {} : { httpStatus:result.httpStatus as number }), ...(result.body ? { body:result.body as ContentHandle } : {}), ...(result.writeBinding ? { writeBinding:result.writeBinding as WriteBinding } : {}) };
  } });
}
