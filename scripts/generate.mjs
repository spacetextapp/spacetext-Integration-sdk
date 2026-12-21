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
const allowed = new Set(['$schema','$id','title','x-wireLimits','$defs','$ref','oneOf','allOf','type','properties','required','additionalProperties','const','enum','minLength','maxLength','minimum','maximum','items','maxItems']);
let functions = [], count = 0;
const cache = new WeakMap();
function swift(node) {
  if (cache.has(node)) return cache.get(node);
  const shape = node.$ref ? ['$ref'] : node.oneOf ? ['oneOf'] : node.allOf ? ['allOf'] : node.const !== undefined ? ['const'] : node.type === 'object' ? ['type','properties','required','additionalProperties'] : node.type === 'array' ? ['type','items','maxItems'] : node.type === 'boolean' ? ['type'] : node.type === 'integer' ? ['type','minimum','maximum'] : node.enum ? ['type','enum'] : ['type','minLength','maxLength'];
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
  } else if (node.allOf) {
    tests.push(`return ${node.allOf.map(n => `${swift(n)}(value)`).join(' && ')}`);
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
  } else if (node.type === 'boolean') {
    tests.push('return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()');
  } else if (node.type === 'integer') {
    tests.push(`guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }`, `let d = n.doubleValue`, `return d.isFinite && d.rounded() == d && d >= ${node.minimum} && d <= ${node.maximum}`);
  } else if (node.type === 'string' || node.const !== undefined) {
    tests.push('guard let text = value as? String else { return false }');
    if (node.const !== undefined) tests.push(`return text == ${JSON.stringify(node.const)}`);
    else if (node.enum) tests.push(`return ${JSON.stringify(node.enum)}.contains(text)`);
    else tests.push(`return text.unicodeScalars.count >= ${node.minLength} && text.unicodeScalars.count <= ${node.maxLength}`);
  } else throw new Error(`Unsupported schema node: ${JSON.stringify(node)}`);
  functions.push(`@inline(never) private func ${name}(_ value: Any) -> Bool {\n    ${tests.join('\n    ')}\n}`);
  return name;
}
const root = swift(schema);
const serviceRequest = swift(schema.$defs.HostServiceRequest);
const serviceResponse = swift(schema.$defs.HostServiceResponse);
const providerRequest = swift(schema.$defs.ProviderRequest);
const providerResponse = swift(schema.$defs.ProviderResponse);
const providerDeclarations = swift(schema.$defs.ProviderDeclarations);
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
await emit('swift/Protocol.generated.swift', `import Foundation\nimport CoreFoundation\n\n${wireSwift}\npublic struct ValidatedEnvelope {\n    public let json: [String: Any]\n    public init(data: Data) throws {\n        let value = try wireJSONObject(data)\n        func depth(_ value: Any) -> Int {\n            if let o = value as? [String: Any] { return 1 + (o.values.map(depth).max() ?? 0) }\n            if let a = value as? [Any] { return 1 + (a.map(depth).max() ?? 0) }\n            return 0\n        }\n        guard depth(value) <= ${limits.maxDepth}, ${root}(value), let object = value as? [String: Any] else { throw ProtocolValidationError.invalidEnvelope }\n        self.json = object\n    }\n}\n\n${serviceSwift('ValidatedHostServiceRequest', serviceRequest)}\n${serviceSwift('ValidatedHostServiceResponse', serviceResponse)}\n${serviceSwift('ValidatedProviderRequest', providerRequest)}\n${serviceSwift('ValidatedProviderResponse', providerResponse)}\n${declarationSwift(providerDeclarations)}\n${functions.join('\n\n')}\n`);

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

await emit('src/provider-types.generated.ts', await compile({ ...schema, oneOf:[{ $ref:'#/$defs/ProviderRequest' },{ $ref:'#/$defs/ProviderResponse' },{ $ref:'#/$defs/ProviderDeclarations' }] }, 'ProviderEnvelope', { bannerComment:'', unreachableDefinitions:true, maxItems:0 }));

function declarationSwift(check) {
  return `public struct ValidatedProviderDeclarations {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], ${check}(object), validProviderDeclarationSemantics(object) else { throw ProtocolValidationError.invalidEnvelope }
        self.json = object
    }
}
` + String.raw`
private func providerHTTPSOrigin(_ endpoint: String) -> String? {
    let pattern = #"^(https://[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?(?::[1-9][0-9]{0,4})?)(/[^?#\\]*)?$"#
    let expression = try! NSRegularExpression(pattern: pattern)
    let text = endpoint as NSString
    guard let match = expression.firstMatch(in: endpoint, range: NSRange(location: 0, length: text.length)), match.range.length == text.length else { return nil }
    // Match the ECMAScript whitespace set; a trailing anchor must not pass a newline.
    for scalar in endpoint.unicodeScalars {
        let n = scalar.value
        if (9...13).contains(n) || n == 32 || n == 160 || n == 5760 || (8192...8202).contains(n) || n == 8232 || n == 8233 || n == 8239 || n == 8287 || n == 12288 || n == 65279 { return nil }
    }
    return text.substring(with: match.range(at: 1))
}
private func validProviderDeclarationSemantics(_ object: [String: Any]) -> Bool {
    let origins = object["networkOrigins"] as! [String]
    for origin in origins { guard providerHTTPSOrigin(origin) == origin else { return false } }
    func endpointAllowed(_ endpoint: String) -> Bool {
        guard let origin = providerHTTPSOrigin(endpoint) else { return false }
        return origins.contains(origin)
    }
    if let configuration = object["configuration"] as? [String: Any] {
        let fields = configuration["fields"] as! [[String: Any]]
        // Compare identifiers as raw UTF-8; Swift canonical equivalence must not merge distinct IDs.
        let ids = fields.map { Data(($0["id"] as! String).utf8) }
        guard Set(ids).count == fields.count else { return false }
        let byID = Dictionary(uniqueKeysWithValues: zip(ids, fields))
        var complete = Set<Data>()
        func visit(_ id: Data, _ active: Set<Data>) -> Bool {
            if complete.contains(id) { return true }
            guard !active.contains(id), let field = byID[id] else { return false }
            let next = active.union([id])
            for dependency in field["dependsOn"] as? [String] ?? [] { if !visit(Data(dependency.utf8), next) { return false } }
            complete.insert(id)
            return true
        }
        for field in fields {
            guard visit(Data((field["id"] as! String).utf8), []) else { return false }
            let kind = field["kind"] as! String
            let role = field["role"] as! String
            if kind == "choice" {
                let options = field["options"] as! [[String: Any]]
                let values = options.map { $0["value"] as! String }
                guard !values.isEmpty, Set(values.map { Data($0.utf8) }).count == values.count else { return false }
                if let value = field["default"] as? String, !values.contains(where: { Data($0.utf8) == Data(value.utf8) }) { return false }
            }
            if kind == "url", let value = field["default"] as? String, !endpointAllowed(value) { return false }
            if role == "location" && kind != "location" || kind == "location" && role != "location" && role != "extension" { return false }
        }
    }
    if let account = object["account"] as? [String: Any] {
        guard object["authentication"] as! String == "host-account" else { return false }
        let methods = account["methods"] as! [[String: Any]]
        guard !methods.isEmpty, Set(methods.map { Data(($0["id"] as! String).utf8) }).count == methods.count else { return false }
        for method in methods where method["kind"] as! String == "oauth2" {
            var endpoints = [method["authorizationEndpoint"] as! String, method["tokenEndpoint"] as! String]
            if let refresh = method["refreshEndpoint"] as? String { endpoints.append(refresh) }
            guard endpoints.allSatisfy(endpointAllowed) else { return false }
            if method["clientConfiguration"] as! String == "public-client" {
                guard method["clientID"] is String, method["clientAuthentication"] as! String == "none" else { return false }
            }
            let scopes = method["scopes"] as! [String]
            guard Set(scopes.map { Data($0.utf8) }).count == scopes.count else { return false }
        }
        for method in methods where method["kind"] as! String == "host-platform" {
            let allowed = method["provider"] as! String == "google"
                ? Set(["https://www.googleapis.com/auth/drive.file", "https://www.googleapis.com/auth/documents"])
                : Set([
                    "offline_access", "docx:document",
                    "docx:document:create", "docx:document:write_only", "docx:document:readonly",
                    "wiki:node:create", "wiki:node:read",
                    "wiki:node:retrieve", "wiki:space:retrieve", "drive:drive.metadata:readonly",
                    "space:document:retrieve", "docs:document.media:upload",
                    "board:whiteboard:node:create", "space:document:delete",
                ])
            let scopes = method["scopes"] as! [String]
            guard method["provider"] as! String != "google" || method["flow"] as! String == "browser-pkce",
                method["provider"] as! String != "feishu" || method["flow"] as! String == "device-registration",
                !scopes.isEmpty, scopes.allSatisfy(allowed.contains)
            else { return false }
        }
    }
    return true
}
`;
}
