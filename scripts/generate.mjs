import { readFile, writeFile, rename, rm } from 'node:fs/promises';
import { compile } from 'json-schema-to-typescript';
const schema = JSON.parse(await readFile('schema/protocol-v1.schema.json', 'utf8'));
const check = process.argv.includes('--check');
async function emit(path, text) {
  if (check) {
    if (await readFile(path, 'utf8') !== text) throw new Error(`Stale generated file: ${path}`);
  } else {
    if (await readFile(path, 'utf8').catch(error => { if (error.code !== 'ENOENT') throw error; return undefined; }) === text) return;
    const temporary = `${path}.${process.pid}.tmp`;
    try { await writeFile(temporary, text, { flag: 'wx' }); await rename(temporary, path); }
    finally { await rm(temporary, { force: true }); }
  }
}
const allowed = new Set(['$schema','$id','title','x-wireLimits','$defs','$ref','oneOf','type','properties','required','additionalProperties','const','enum','minLength','maxLength','minimum','maximum','items','maxItems']);
let functions = [], count = 0;
const cache = new WeakMap();
function swift(node) {
  if (cache.has(node)) return cache.get(node);
  const shape = node.$ref ? ['$ref'] : node.oneOf ? ['oneOf'] : node.const !== undefined ? ['const'] : node.type === 'object' ? ['type','properties','required','additionalProperties'] : node.type === 'array' ? ['type','items','maxItems'] : node.type === 'integer' ? ['type','minimum','maximum'] : node.enum ? ['type','enum'] : ['type','minLength','maxLength'];
  const permitted = new Set([...shape, ...(node === schema ? ['$schema','$id','title','x-wireLimits','$defs'] : [])]);
  for (const key of Object.keys(node)) if (!permitted.has(key)) throw new Error(`Unsupported keyword in schema node: ${key}`);
  for (const key of Object.keys(node)) if (!allowed.has(key)) throw new Error(`Unsupported schema keyword: ${key}`);
  const name = `check${count++}`, tests = [];
  cache.set(node, name);
  if (node.$ref) {
    const def = schema.$defs[node.$ref.replace('#/$defs/', '')];
    if (!def) throw new Error(`Unsupported reference: ${node.$ref}`);
    tests.push(`return ${swift(def)}(value)`);
  } else if (node.oneOf) {
    const calls = node.oneOf.map(n => `${swift(n)}(value) ? 1 : 0`);
    tests.push(`return [${calls.join(', ')}].reduce(0, +) == 1`);
  } else if (node.type === 'object') {
    if (node.additionalProperties !== false) throw new Error('Objects must be closed');
    tests.push('guard let object = value as? [String: Any] else { return false }');
    tests.push(`guard Set(object.keys).isSubset(of: Set(${JSON.stringify(Object.keys(node.properties))} as [String])) else { return false }`);
    for (const [key, child] of Object.entries(node.properties)) {
      const f = swift(child);
      tests.push(node.required.includes(key) ? `guard let v${tests.length} = object[${JSON.stringify(key)}], ${f}(v${tests.length}) else { return false }` : `if let v = object[${JSON.stringify(key)}], !${f}(v) { return false }`);
    }
    tests.push('return true');
  } else if (node.type === 'array') {
    tests.push(`guard let items = value as? [Any], items.count <= ${node.maxItems} else { return false }`, `return items.allSatisfy { ${swift(node.items)}($0) }`);
  } else if (node.type === 'integer') {
    tests.push(`guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }`, `let d = n.doubleValue`, `return d.isFinite && d.rounded() == d && d >= ${node.minimum} && d <= ${node.maximum}`);
  } else if (node.type === 'string' || node.const !== undefined) {
    tests.push('guard let text = value as? String else { return false }');
    if (node.const !== undefined) tests.push(`return text == ${JSON.stringify(node.const)}`);
    else if (node.enum) tests.push(`return ${JSON.stringify(node.enum)}.contains(text)`);
    else tests.push(`return text.unicodeScalars.count >= ${node.minLength} && text.unicodeScalars.count <= ${node.maxLength}`);
  } else throw new Error(`Unsupported schema node: ${JSON.stringify(node)}`);
  functions.push(`private func ${name}(_ value: Any) -> Bool {\n    ${tests.join('\n    ')}\n}`);
  return name;
}
const root = swift(schema);
const serviceRequest = swift(schema.$defs.HostServiceRequest);
const serviceResponse = swift(schema.$defs.HostServiceResponse);
const limits = schema['x-wireLimits'];
await emit('src/protocol.generated.ts', await compile(schema, 'ProtocolEnvelope', { bannerComment: '', unreachableDefinitions: true, maxItems: 0 }));
await emit('src/wire-limits.generated.ts', `export const wireLimits = ${JSON.stringify(limits)} as const;\n`);
const wireSwift = `public enum ProtocolValidationError: Error { case invalidEnvelope, frameTooLarge }
private func wireJSONObject(_ data: Data) throws -> Any {
    guard data.count <= ${limits.maxBytes} else { throw ProtocolValidationError.frameTooLarge }
    guard !data.starts(with: [0xef, 0xbb, 0xbf]), !data.contains(0), String(data: data, encoding: .utf8) != nil, !hasTrailingJSONComma(data) else { throw ProtocolValidationError.invalidEnvelope }
    do { return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) }
    catch { throw ProtocolValidationError.invalidEnvelope }
}
private func hasTrailingJSONComma(_ data: Data) -> Bool {
    var quoted = false
    var escaped = false
    var previous: UInt8 = 0
    for byte in data {
        if quoted {
            if escaped { escaped = false }
            else if byte == 92 { escaped = true }
            else if byte == 34 { quoted = false; previous = byte }
        } else {
            if byte == 34 { quoted = true }
            else if (byte == 93 || byte == 125) && previous == 44 { return true }
            if byte != 32 && byte != 9 && byte != 10 && byte != 13 { previous = byte }
        }
    }
    return false
}
`;
await emit('swift/Protocol.generated.swift', `import Foundation\nimport CoreFoundation\n\n${wireSwift}\npublic struct ValidatedEnvelope {\n    public let json: [String: Any]\n    public init(data: Data) throws {\n        let value = try wireJSONObject(data)\n        func depth(_ value: Any) -> Int {\n            if let o = value as? [String: Any] { return 1 + (o.values.map(depth).max() ?? 0) }\n            if let a = value as? [Any] { return 1 + (a.map(depth).max() ?? 0) }\n            return 0\n        }\n        guard depth(value) <= ${limits.maxDepth}, ${root}(value), let object = value as? [String: Any] else { throw ProtocolValidationError.invalidEnvelope }\n        self.json = object\n    }\n}\n\n${serviceSwift('ValidatedHostServiceRequest', serviceRequest)}\n${serviceSwift('ValidatedHostServiceResponse', serviceResponse)}\n${functions.join('\n\n')}\n`);

function serviceSwift(name, check) {
  return `public struct ${name} {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], ${check}(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}
`;
}
await emit('src/service-schema.generated.ts', `export const serviceSchema = ${JSON.stringify({ $defs: schema.$defs })} as const;\n`);

await emit('src/service-types.generated.ts', await compile({ ...schema, oneOf:[{ $ref:'#/$defs/HostServiceRequest' },{ $ref:'#/$defs/HostServiceResponse' }] }, 'HostServiceEnvelope', { bannerComment:'', unreachableDefinitions:true, maxItems:0 }));
