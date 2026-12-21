import Foundation
import CoreFoundation

public enum ProtocolValidationError: Error { case invalidEnvelope, frameTooLarge }
private func wireJSONObject(_ data: Data) throws -> Any {
    guard data.count <= 65536 else { throw ProtocolValidationError.frameTooLarge }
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

public struct ValidatedEnvelope {
    public let json: [String: Any]
    public init(data: Data) throws {
        let value = try wireJSONObject(data)
        func depth(_ value: Any) -> Int {
            if let o = value as? [String: Any] { return 1 + (o.values.map(depth).max() ?? 0) }
            if let a = value as? [Any] { return 1 + (a.map(depth).max() ?? 0) }
            return 0
        }
        guard depth(value) <= 16, check0(value), let object = value as? [String: Any] else { throw ProtocolValidationError.invalidEnvelope }
        self.json = object
    }
}

public struct ValidatedHostServiceRequest {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check630(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedHostServiceResponse {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check663(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedProviderRequest {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check699(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedProviderResponse {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check792(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedProviderDeclarations {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check877(object), validProviderDeclarationSemantics(object) else { throw ProtocolValidationError.invalidEnvelope }
        self.json = object
    }
}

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

@inline(never) private func check3(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check4(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check6(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check5(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check7(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check8(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check9(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check11(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 128
}

@inline(never) private func check10(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check12(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

@inline(never) private func check13(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check14(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check16(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check15(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check16($0) }
}

@inline(never) private func check17(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prepare"
}

@inline(never) private func check18(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

@inline(never) private func check23(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check24(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 128
}

@inline(never) private func check25(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check22(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["handle","digest","revision"] as [String])) else { return false }
    guard let v2 = object["handle"], check23(v2) else { return false }
    guard let v3 = object["digest"], check24(v3) else { return false }
    guard let v4 = object["revision"], check25(v4) else { return false }
    return true
}

@inline(never) private func check21(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check26(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check27(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check28(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check31(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "absent"
}

@inline(never) private func check30(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check31(v2) else { return false }
    return true
}

@inline(never) private func check33(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "version"
}

@inline(never) private func check34(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check32(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","version"] as [String])) else { return false }
    guard let v2 = object["kind"], check33(v2) else { return false }
    guard let v3 = object["version"], check34(v3) else { return false }
    return true
}

@inline(never) private func check29(_ value: Any) -> Bool {
    return [check30(value) ? 1 : 0, check32(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check35(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","approved-handles"].contains(text)
}

@inline(never) private func check37(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check36(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check37($0) }
}

@inline(never) private func check41(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check42(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["content","resource"].contains(text)
}

@inline(never) private func check40(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["origin","purpose"] as [String])) else { return false }
    guard let v2 = object["origin"], check41(v2) else { return false }
    guard let v3 = object["purpose"], check42(v3) else { return false }
    return true
}

@inline(never) private func check39(_ value: Any) -> Bool {
    return check40(value)
}

@inline(never) private func check38(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check39($0) }
}

@inline(never) private func check20(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["snapshot","accountID","targetID","mappingVersion","remotePrecondition","resourcePolicy","resources","destinations"] as [String])) else { return false }
    guard let v2 = object["snapshot"], check21(v2) else { return false }
    if let v = object["accountID"], !check26(v) { return false }
    guard let v4 = object["targetID"], check27(v4) else { return false }
    guard let v5 = object["mappingVersion"], check28(v5) else { return false }
    guard let v6 = object["remotePrecondition"], check29(v6) else { return false }
    guard let v7 = object["resourcePolicy"], check35(v7) else { return false }
    guard let v8 = object["resources"], check36(v8) else { return false }
    guard let v9 = object["destinations"], check38(v9) else { return false }
    return true
}

@inline(never) private func check19(_ value: Any) -> Bool {
    return check20(value)
}

@inline(never) private func check2(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check3(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check4(v3) else { return false }
    guard let v4 = object["callID"], check5(v4) else { return false }
    guard let v5 = object["runID"], check7(v5) else { return false }
    guard let v6 = object["operationID"], check8(v6) else { return false }
    guard let v7 = object["integrationID"], check9(v7) else { return false }
    guard let v8 = object["packageVersion"], check10(v8) else { return false }
    guard let v9 = object["module"], check12(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check13(v10) else { return false }
    guard let v11 = object["cancellationID"], check14(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check15(v12) else { return false }
    guard let v13 = object["phase"], check17(v13) else { return false }
    guard let v14 = object["direction"], check18(v14) else { return false }
    guard let v15 = object["payload"], check19(v15) else { return false }
    return true
}

@inline(never) private func check1(_ value: Any) -> Bool {
    return check2(value)
}

@inline(never) private func check45(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check46(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check47(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check48(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check49(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check50(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check51(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check52(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

@inline(never) private func check53(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check54(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check56(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check55(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check56($0) }
}

@inline(never) private func check57(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prepare"
}

@inline(never) private func check58(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

@inline(never) private func check62(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "no-change"
}

@inline(never) private func check63(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check61(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check62(v2) else { return false }
    guard let v3 = object["reason"], check63(v3) else { return false }
    return true
}

@inline(never) private func check65(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "blocked"
}

@inline(never) private func check66(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["unsupported","conflict","permission","invalid-input"].contains(text)
}

@inline(never) private func check67(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check64(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","code","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check65(v2) else { return false }
    guard let v3 = object["code"], check66(v3) else { return false }
    guard let v4 = object["reason"], check67(v4) else { return false }
    return true
}

@inline(never) private func check69(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "plan"
}

@inline(never) private func check72(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check73(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check74(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check75(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check76(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check77(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check78(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check79(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check82(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "absent"
}

@inline(never) private func check81(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check82(v2) else { return false }
    return true
}

@inline(never) private func check84(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "version"
}

@inline(never) private func check85(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check83(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","version"] as [String])) else { return false }
    guard let v2 = object["kind"], check84(v2) else { return false }
    guard let v3 = object["version"], check85(v3) else { return false }
    return true
}

@inline(never) private func check80(_ value: Any) -> Bool {
    return [check81(value) ? 1 : 0, check83(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check86(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","approved-handles"].contains(text)
}

@inline(never) private func check88(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check87(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check88($0) }
}

@inline(never) private func check90(_ value: Any) -> Bool {
    return check40(value)
}

@inline(never) private func check89(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check90($0) }
}

@inline(never) private func check91(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 4096
}

@inline(never) private func check93(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check92(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check93($0) }
}

@inline(never) private func check94(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check71(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["planID","operationID","integrationID","packageVersion","snapshot","accountID","targetID","mappingVersion","remotePrecondition","resourcePolicy","resources","destinations","summary","losses","preparedContent"] as [String])) else { return false }
    guard let v2 = object["planID"], check72(v2) else { return false }
    guard let v3 = object["operationID"], check73(v3) else { return false }
    guard let v4 = object["integrationID"], check74(v4) else { return false }
    guard let v5 = object["packageVersion"], check75(v5) else { return false }
    guard let v6 = object["snapshot"], check76(v6) else { return false }
    if let v = object["accountID"], !check77(v) { return false }
    guard let v8 = object["targetID"], check78(v8) else { return false }
    guard let v9 = object["mappingVersion"], check79(v9) else { return false }
    guard let v10 = object["remotePrecondition"], check80(v10) else { return false }
    guard let v11 = object["resourcePolicy"], check86(v11) else { return false }
    guard let v12 = object["resources"], check87(v12) else { return false }
    guard let v13 = object["destinations"], check89(v13) else { return false }
    guard let v14 = object["summary"], check91(v14) else { return false }
    guard let v15 = object["losses"], check92(v15) else { return false }
    guard let v16 = object["preparedContent"], check94(v16) else { return false }
    return true
}

@inline(never) private func check70(_ value: Any) -> Bool {
    return check71(value)
}

@inline(never) private func check68(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","plan"] as [String])) else { return false }
    guard let v2 = object["status"], check69(v2) else { return false }
    guard let v3 = object["plan"], check70(v3) else { return false }
    return true
}

@inline(never) private func check60(_ value: Any) -> Bool {
    return [check61(value) ? 1 : 0, check64(value) ? 1 : 0, check68(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check59(_ value: Any) -> Bool {
    return check60(value)
}

@inline(never) private func check44(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check45(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check46(v3) else { return false }
    guard let v4 = object["callID"], check47(v4) else { return false }
    guard let v5 = object["runID"], check48(v5) else { return false }
    guard let v6 = object["operationID"], check49(v6) else { return false }
    guard let v7 = object["integrationID"], check50(v7) else { return false }
    guard let v8 = object["packageVersion"], check51(v8) else { return false }
    guard let v9 = object["module"], check52(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check53(v10) else { return false }
    guard let v11 = object["cancellationID"], check54(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check55(v12) else { return false }
    guard let v13 = object["phase"], check57(v13) else { return false }
    guard let v14 = object["direction"], check58(v14) else { return false }
    guard let v15 = object["payload"], check59(v15) else { return false }
    return true
}

@inline(never) private func check43(_ value: Any) -> Bool {
    return check44(value)
}

@inline(never) private func check97(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check98(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check99(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check100(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check101(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check102(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check103(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check104(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

@inline(never) private func check105(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check106(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check108(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check107(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check108($0) }
}

@inline(never) private func check109(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "apply"
}

@inline(never) private func check110(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

@inline(never) private func check113(_ value: Any) -> Bool {
    return check71(value)
}

@inline(never) private func check114(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check112(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["plan","reviewGrantID"] as [String])) else { return false }
    guard let v2 = object["plan"], check113(v2) else { return false }
    guard let v3 = object["reviewGrantID"], check114(v3) else { return false }
    return true
}

@inline(never) private func check111(_ value: Any) -> Bool {
    return check112(value)
}

@inline(never) private func check96(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check97(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check98(v3) else { return false }
    guard let v4 = object["callID"], check99(v4) else { return false }
    guard let v5 = object["runID"], check100(v5) else { return false }
    guard let v6 = object["operationID"], check101(v6) else { return false }
    guard let v7 = object["integrationID"], check102(v7) else { return false }
    guard let v8 = object["packageVersion"], check103(v8) else { return false }
    guard let v9 = object["module"], check104(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check105(v10) else { return false }
    guard let v11 = object["cancellationID"], check106(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check107(v12) else { return false }
    guard let v13 = object["phase"], check109(v13) else { return false }
    guard let v14 = object["direction"], check110(v14) else { return false }
    guard let v15 = object["payload"], check111(v15) else { return false }
    return true
}

@inline(never) private func check95(_ value: Any) -> Bool {
    return check96(value)
}

@inline(never) private func check117(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check118(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check119(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check120(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check121(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check122(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check123(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check124(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

@inline(never) private func check125(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check126(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check128(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check127(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check128($0) }
}

@inline(never) private func check129(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "apply"
}

@inline(never) private func check130(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

@inline(never) private func check134(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "confirmed"
}

@inline(never) private func check135(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check136(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check137(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check140(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check141(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 4096
}

@inline(never) private func check139(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["operationID","token"] as [String])) else { return false }
    guard let v2 = object["operationID"], check140(v2) else { return false }
    guard let v3 = object["token"], check141(v3) else { return false }
    return true
}

@inline(never) private func check138(_ value: Any) -> Bool {
    return check139(value)
}

@inline(never) private func check133(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","operationID","remoteID","writtenVersion","reconciliation"] as [String])) else { return false }
    guard let v2 = object["status"], check134(v2) else { return false }
    guard let v3 = object["operationID"], check135(v3) else { return false }
    guard let v4 = object["remoteID"], check136(v4) else { return false }
    guard let v5 = object["writtenVersion"], check137(v5) else { return false }
    guard let v6 = object["reconciliation"], check138(v6) else { return false }
    return true
}

@inline(never) private func check143(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "not-written"
}

@inline(never) private func check144(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check145(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check142(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","operationID","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check143(v2) else { return false }
    guard let v3 = object["operationID"], check144(v3) else { return false }
    guard let v4 = object["reason"], check145(v4) else { return false }
    return true
}

@inline(never) private func check147(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "unknown"
}

@inline(never) private func check148(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check149(_ value: Any) -> Bool {
    return check139(value)
}

@inline(never) private func check146(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","operationID","reconciliation"] as [String])) else { return false }
    guard let v2 = object["status"], check147(v2) else { return false }
    guard let v3 = object["operationID"], check148(v3) else { return false }
    guard let v4 = object["reconciliation"], check149(v4) else { return false }
    return true
}

@inline(never) private func check132(_ value: Any) -> Bool {
    return [check133(value) ? 1 : 0, check142(value) ? 1 : 0, check146(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check131(_ value: Any) -> Bool {
    return check132(value)
}

@inline(never) private func check116(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check117(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check118(v3) else { return false }
    guard let v4 = object["callID"], check119(v4) else { return false }
    guard let v5 = object["runID"], check120(v5) else { return false }
    guard let v6 = object["operationID"], check121(v6) else { return false }
    guard let v7 = object["integrationID"], check122(v7) else { return false }
    guard let v8 = object["packageVersion"], check123(v8) else { return false }
    guard let v9 = object["module"], check124(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check125(v10) else { return false }
    guard let v11 = object["cancellationID"], check126(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check127(v12) else { return false }
    guard let v13 = object["phase"], check129(v13) else { return false }
    guard let v14 = object["direction"], check130(v14) else { return false }
    guard let v15 = object["payload"], check131(v15) else { return false }
    return true
}

@inline(never) private func check115(_ value: Any) -> Bool {
    return check116(value)
}

@inline(never) private func check152(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check153(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check154(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check155(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check156(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check157(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check158(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check159(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

@inline(never) private func check160(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check161(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check163(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check162(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check163($0) }
}

@inline(never) private func check164(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "verify"
}

@inline(never) private func check165(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

@inline(never) private func check168(_ value: Any) -> Bool {
    return check71(value)
}

@inline(never) private func check169(_ value: Any) -> Bool {
    return check132(value)
}

@inline(never) private func check170(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["saved","failed","not-required"].contains(text)
}

@inline(never) private func check167(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["plan","receipt","localSave"] as [String])) else { return false }
    guard let v2 = object["plan"], check168(v2) else { return false }
    if let v = object["receipt"], !check169(v) { return false }
    guard let v4 = object["localSave"], check170(v4) else { return false }
    return true
}

@inline(never) private func check166(_ value: Any) -> Bool {
    return check167(value)
}

@inline(never) private func check151(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check152(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check153(v3) else { return false }
    guard let v4 = object["callID"], check154(v4) else { return false }
    guard let v5 = object["runID"], check155(v5) else { return false }
    guard let v6 = object["operationID"], check156(v6) else { return false }
    guard let v7 = object["integrationID"], check157(v7) else { return false }
    guard let v8 = object["packageVersion"], check158(v8) else { return false }
    guard let v9 = object["module"], check159(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check160(v10) else { return false }
    guard let v11 = object["cancellationID"], check161(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check162(v12) else { return false }
    guard let v13 = object["phase"], check164(v13) else { return false }
    guard let v14 = object["direction"], check165(v14) else { return false }
    guard let v15 = object["payload"], check166(v15) else { return false }
    return true
}

@inline(never) private func check150(_ value: Any) -> Bool {
    return check151(value)
}

@inline(never) private func check173(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check174(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check175(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check176(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check177(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check178(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check179(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check180(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

@inline(never) private func check181(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check182(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check184(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check183(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check184($0) }
}

@inline(never) private func check185(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "verify"
}

@inline(never) private func check186(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

@inline(never) private func check189(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["confirmed","not-written","unknown"].contains(text)
}

@inline(never) private func check190(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["matches-plan","changed","missing","unknown"].contains(text)
}

@inline(never) private func check191(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check192(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check193(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check188(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["originalOperation","currentTarget","remoteID","observedVersion","remoteSnapshot"] as [String])) else { return false }
    guard let v2 = object["originalOperation"], check189(v2) else { return false }
    guard let v3 = object["currentTarget"], check190(v3) else { return false }
    if let v = object["remoteID"], !check191(v) { return false }
    if let v = object["observedVersion"], !check192(v) { return false }
    if let v = object["remoteSnapshot"], !check193(v) { return false }
    return true
}

@inline(never) private func check187(_ value: Any) -> Bool {
    return check188(value)
}

@inline(never) private func check172(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check173(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check174(v3) else { return false }
    guard let v4 = object["callID"], check175(v4) else { return false }
    guard let v5 = object["runID"], check176(v5) else { return false }
    guard let v6 = object["operationID"], check177(v6) else { return false }
    guard let v7 = object["integrationID"], check178(v7) else { return false }
    guard let v8 = object["packageVersion"], check179(v8) else { return false }
    guard let v9 = object["module"], check180(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check181(v10) else { return false }
    guard let v11 = object["cancellationID"], check182(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check183(v12) else { return false }
    guard let v13 = object["phase"], check185(v13) else { return false }
    guard let v14 = object["direction"], check186(v14) else { return false }
    guard let v15 = object["payload"], check187(v15) else { return false }
    return true
}

@inline(never) private func check171(_ value: Any) -> Bool {
    return check172(value)
}

@inline(never) private func check196(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check197(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check198(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check199(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check200(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check201(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check202(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check203(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "sync"
}

@inline(never) private func check204(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check205(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check207(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check206(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check207($0) }
}

@inline(never) private func check208(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prepare"
}

@inline(never) private func check209(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

@inline(never) private func check213(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "analyze"
}

@inline(never) private func check214(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check215(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check217(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 64 && text.unicodeScalars.count <= 64
}

@inline(never) private func check216(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check222(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "file"
}

@inline(never) private func check223(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check224(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

@inline(never) private func check227(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "binary"
}

@inline(never) private func check226(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check227(v2) else { return false }
    return true
}

@inline(never) private func check229(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "text"
}

@inline(never) private func check230(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check232(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 255
}

@inline(never) private func check231(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 8 else { return false }
    return items.allSatisfy { check232($0) }
}

@inline(never) private func check233(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["lf","crlf","cr","mixed"].contains(text)
}

@inline(never) private func check228(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","encoding","bom","newline"] as [String])) else { return false }
    guard let v2 = object["kind"], check229(v2) else { return false }
    guard let v3 = object["encoding"], check230(v3) else { return false }
    guard let v4 = object["bom"], check231(v4) else { return false }
    guard let v5 = object["newline"], check233(v5) else { return false }
    return true
}

@inline(never) private func check225(_ value: Any) -> Bool {
    return [check226(value) ? 1 : 0, check228(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check221(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","content","byteLength","format"] as [String])) else { return false }
    guard let v2 = object["kind"], check222(v2) else { return false }
    guard let v3 = object["content"], check223(v3) else { return false }
    guard let v4 = object["byteLength"], check224(v4) else { return false }
    guard let v5 = object["format"], check225(v5) else { return false }
    return true
}

@inline(never) private func check235(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "structured"
}

@inline(never) private func check236(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check237(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

@inline(never) private func check238(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check239(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check234(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","content","byteLength","revision","mappingVersion"] as [String])) else { return false }
    guard let v2 = object["kind"], check235(v2) else { return false }
    guard let v3 = object["content"], check236(v3) else { return false }
    guard let v4 = object["byteLength"], check237(v4) else { return false }
    guard let v5 = object["revision"], check238(v5) else { return false }
    guard let v6 = object["mappingVersion"], check239(v6) else { return false }
    return true
}

@inline(never) private func check220(_ value: Any) -> Bool {
    return [check221(value) ? 1 : 0, check234(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check219(_ value: Any) -> Bool {
    return check220(value)
}

@inline(never) private func check240(_ value: Any) -> Bool {
    return check220(value)
}

@inline(never) private func check241(_ value: Any) -> Bool {
    return check220(value)
}

@inline(never) private func check242(_ value: Any) -> Bool {
    return check220(value)
}

@inline(never) private func check218(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["local","remote","baseLocal","baseRemote"] as [String])) else { return false }
    guard let v2 = object["local"], check219(v2) else { return false }
    guard let v3 = object["remote"], check240(v3) else { return false }
    if let v = object["baseLocal"], !check241(v) { return false }
    if let v = object["baseRemote"], !check242(v) { return false }
    return true
}

@inline(never) private func check243(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check212(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","analysisID","analysisGeneration","inputDigest","input","mappingVersion"] as [String])) else { return false }
    guard let v2 = object["kind"], check213(v2) else { return false }
    guard let v3 = object["analysisID"], check214(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check215(v4) else { return false }
    guard let v5 = object["inputDigest"], check216(v5) else { return false }
    guard let v6 = object["input"], check218(v6) else { return false }
    guard let v7 = object["mappingVersion"], check243(v7) else { return false }
    return true
}

@inline(never) private func check245(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "materialize"
}

@inline(never) private func check246(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check247(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check248(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check249(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check250(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check253(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check254(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check255(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check256(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check257(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check258(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["local","remote","merged","copy"].contains(text)
}

@inline(never) private func check259(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","local","remote","both"].contains(text)
}

@inline(never) private func check260(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check252(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["resolutionID","analysisID","analysisGeneration","inputDigest","comparisonDigest","kind","effect","content"] as [String])) else { return false }
    guard let v2 = object["resolutionID"], check253(v2) else { return false }
    guard let v3 = object["analysisID"], check254(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check255(v4) else { return false }
    guard let v5 = object["inputDigest"], check256(v5) else { return false }
    guard let v6 = object["comparisonDigest"], check257(v6) else { return false }
    guard let v7 = object["kind"], check258(v7) else { return false }
    guard let v8 = object["effect"], check259(v8) else { return false }
    guard let v9 = object["content"], check260(v9) else { return false }
    return true
}

@inline(never) private func check251(_ value: Any) -> Bool {
    return check252(value)
}

@inline(never) private func check263(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check264(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check265(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check266(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check267(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check268(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check269(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check270(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check271(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check272(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check273(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check274(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check275(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check279(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "absent"
}

@inline(never) private func check278(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check279(v2) else { return false }
    return true
}

@inline(never) private func check281(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "version"
}

@inline(never) private func check282(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check280(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","version"] as [String])) else { return false }
    guard let v2 = object["kind"], check281(v2) else { return false }
    guard let v3 = object["version"], check282(v3) else { return false }
    return true
}

@inline(never) private func check277(_ value: Any) -> Bool {
    return [check278(value) ? 1 : 0, check280(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check276(_ value: Any) -> Bool {
    return check277(value)
}

@inline(never) private func check284(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check283(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check284($0) }
}

@inline(never) private func check286(_ value: Any) -> Bool {
    return check40(value)
}

@inline(never) private func check285(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check286($0) }
}

@inline(never) private func check262(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["planID","operationID","integrationID","packageVersion","packageDigest","artifactDigest","installationID","installationEpoch","installationGeneration","accountID","bindingID","targetID","mappingVersion","remotePrecondition","resources","destinations"] as [String])) else { return false }
    guard let v2 = object["planID"], check263(v2) else { return false }
    guard let v3 = object["operationID"], check264(v3) else { return false }
    guard let v4 = object["integrationID"], check265(v4) else { return false }
    guard let v5 = object["packageVersion"], check266(v5) else { return false }
    guard let v6 = object["packageDigest"], check267(v6) else { return false }
    if let v = object["artifactDigest"], !check268(v) { return false }
    guard let v8 = object["installationID"], check269(v8) else { return false }
    guard let v9 = object["installationEpoch"], check270(v9) else { return false }
    guard let v10 = object["installationGeneration"], check271(v10) else { return false }
    if let v = object["accountID"], !check272(v) { return false }
    guard let v12 = object["bindingID"], check273(v12) else { return false }
    guard let v13 = object["targetID"], check274(v13) else { return false }
    guard let v14 = object["mappingVersion"], check275(v14) else { return false }
    guard let v15 = object["remotePrecondition"], check276(v15) else { return false }
    guard let v16 = object["resources"], check283(v16) else { return false }
    guard let v17 = object["destinations"], check285(v17) else { return false }
    return true
}

@inline(never) private func check261(_ value: Any) -> Bool {
    return check262(value)
}

@inline(never) private func check244(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","analysisID","analysisGeneration","inputDigest","comparisonDigest","resolutionDigest","resolution","planContext"] as [String])) else { return false }
    guard let v2 = object["kind"], check245(v2) else { return false }
    guard let v3 = object["analysisID"], check246(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check247(v4) else { return false }
    guard let v5 = object["inputDigest"], check248(v5) else { return false }
    guard let v6 = object["comparisonDigest"], check249(v6) else { return false }
    guard let v7 = object["resolutionDigest"], check250(v7) else { return false }
    guard let v8 = object["resolution"], check251(v8) else { return false }
    guard let v9 = object["planContext"], check261(v9) else { return false }
    return true
}

@inline(never) private func check211(_ value: Any) -> Bool {
    return [check212(value) ? 1 : 0, check244(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check210(_ value: Any) -> Bool {
    return check211(value)
}

@inline(never) private func check195(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check196(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check197(v3) else { return false }
    guard let v4 = object["callID"], check198(v4) else { return false }
    guard let v5 = object["runID"], check199(v5) else { return false }
    guard let v6 = object["operationID"], check200(v6) else { return false }
    guard let v7 = object["integrationID"], check201(v7) else { return false }
    guard let v8 = object["packageVersion"], check202(v8) else { return false }
    guard let v9 = object["module"], check203(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check204(v10) else { return false }
    guard let v11 = object["cancellationID"], check205(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check206(v12) else { return false }
    guard let v13 = object["phase"], check208(v13) else { return false }
    guard let v14 = object["direction"], check209(v14) else { return false }
    guard let v15 = object["payload"], check210(v15) else { return false }
    return true
}

@inline(never) private func check194(_ value: Any) -> Bool {
    return check195(value)
}

@inline(never) private func check289(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check290(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check291(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check292(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check293(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check294(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check295(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check296(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "sync"
}

@inline(never) private func check297(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check298(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check300(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check299(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check300($0) }
}

@inline(never) private func check301(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prepare"
}

@inline(never) private func check302(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

@inline(never) private func check307(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "comparison"
}

@inline(never) private func check308(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check309(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check310(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check312(_ value: Any) -> Bool {
    return check220(value)
}

@inline(never) private func check313(_ value: Any) -> Bool {
    return check220(value)
}

@inline(never) private func check314(_ value: Any) -> Bool {
    return check220(value)
}

@inline(never) private func check315(_ value: Any) -> Bool {
    return check220(value)
}

@inline(never) private func check311(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["local","remote","baseLocal","baseRemote"] as [String])) else { return false }
    guard let v2 = object["local"], check312(v2) else { return false }
    guard let v3 = object["remote"], check313(v3) else { return false }
    if let v = object["baseLocal"], !check314(v) { return false }
    if let v = object["baseRemote"], !check315(v) { return false }
    return true
}

@inline(never) private func check317(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "identity"
}

@inline(never) private func check316(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check317(v2) else { return false }
    return true
}

@inline(never) private func check306(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","analysisID","analysisGeneration","inputDigest","representations","mapping"] as [String])) else { return false }
    guard let v2 = object["kind"], check307(v2) else { return false }
    guard let v3 = object["analysisID"], check308(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check309(v4) else { return false }
    guard let v5 = object["inputDigest"], check310(v5) else { return false }
    guard let v6 = object["representations"], check311(v6) else { return false }
    guard let v7 = object["mapping"], check316(v7) else { return false }
    return true
}

@inline(never) private func check305(_ value: Any) -> Bool {
    return check306(value)
}

@inline(never) private func check319(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "no-change"
}

@inline(never) private func check320(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check321(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check322(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check323(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check318(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","analysisID","analysisGeneration","inputDigest","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check319(v2) else { return false }
    guard let v3 = object["analysisID"], check320(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check321(v4) else { return false }
    guard let v5 = object["inputDigest"], check322(v5) else { return false }
    guard let v6 = object["reason"], check323(v6) else { return false }
    return true
}

@inline(never) private func check325(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "blocked"
}

@inline(never) private func check326(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check327(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check328(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check329(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["unsupported","conflict","permission","invalid-input"].contains(text)
}

@inline(never) private func check330(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check324(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","analysisID","analysisGeneration","inputDigest","code","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check325(v2) else { return false }
    guard let v3 = object["analysisID"], check326(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check327(v4) else { return false }
    guard let v5 = object["inputDigest"], check328(v5) else { return false }
    guard let v6 = object["code"], check329(v6) else { return false }
    guard let v7 = object["reason"], check330(v7) else { return false }
    return true
}

@inline(never) private func check332(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "plan"
}

@inline(never) private func check335(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check336(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check337(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check338(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check339(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check340(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check341(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check342(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check343(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check344(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check345(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check346(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check347(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check348(_ value: Any) -> Bool {
    return check277(value)
}

@inline(never) private func check350(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check349(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check350($0) }
}

@inline(never) private func check352(_ value: Any) -> Bool {
    return check40(value)
}

@inline(never) private func check351(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check352($0) }
}

@inline(never) private func check353(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check354(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check355(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check356(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check357(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check358(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check359(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","local","remote","both"].contains(text)
}

@inline(never) private func check360(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check361(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check362(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 4096
}

@inline(never) private func check364(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check363(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check364($0) }
}

@inline(never) private func check367(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["GET","HEAD","POST","PUT","PATCH","DELETE"].contains(text)
}

@inline(never) private func check368(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check369(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check373(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "absent"
}

@inline(never) private func check372(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check373(v2) else { return false }
    return true
}

@inline(never) private func check375(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "version"
}

@inline(never) private func check377(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "fixed"
}

@inline(never) private func check378(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check376(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","value"] as [String])) else { return false }
    guard let v2 = object["kind"], check377(v2) else { return false }
    guard let v3 = object["value"], check378(v3) else { return false }
    return true
}

@inline(never) private func check374(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","version"] as [String])) else { return false }
    guard let v2 = object["kind"], check375(v2) else { return false }
    guard let v3 = object["version"], check376(v3) else { return false }
    return true
}

@inline(never) private func check371(_ value: Any) -> Bool {
    return [check372(value) ? 1 : 0, check374(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check370(_ value: Any) -> Bool {
    return check371(value)
}

@inline(never) private func check366(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["method","url","body","precondition"] as [String])) else { return false }
    guard let v2 = object["method"], check367(v2) else { return false }
    guard let v3 = object["url"], check368(v3) else { return false }
    guard let v4 = object["body"], check369(v4) else { return false }
    guard let v5 = object["precondition"], check370(v5) else { return false }
    return true
}

@inline(never) private func check365(_ value: Any) -> Bool {
    return check366(value)
}

@inline(never) private func check382(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check383(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create-document","update-document","upload-resource","attach-resource","update-title"].contains(text)
}

@inline(never) private func check387(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "fixed"
}

@inline(never) private func check388(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check386(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","id"] as [String])) else { return false }
    guard let v2 = object["kind"], check387(v2) else { return false }
    guard let v3 = object["id"], check388(v3) else { return false }
    return true
}

@inline(never) private func check390(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prior-result"
}

@inline(never) private func check391(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check392(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "remoteID"
}

@inline(never) private func check389(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","childID","field"] as [String])) else { return false }
    guard let v2 = object["kind"], check390(v2) else { return false }
    guard let v3 = object["childID"], check391(v3) else { return false }
    guard let v4 = object["field"], check392(v4) else { return false }
    return true
}

@inline(never) private func check385(_ value: Any) -> Bool {
    return [check386(value) ? 1 : 0, check389(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check384(_ value: Any) -> Bool {
    return check385(value)
}

@inline(never) private func check394(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check393(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check394($0) }
}

@inline(never) private func check398(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "fixed"
}

@inline(never) private func check399(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check397(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","content"] as [String])) else { return false }
    guard let v2 = object["kind"], check398(v2) else { return false }
    guard let v3 = object["content"], check399(v3) else { return false }
    return true
}

@inline(never) private func check401(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "derived"
}

@inline(never) private func check403(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check402(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check403($0) }
}

@inline(never) private func check404(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check407(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check409(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["remoteID","writtenVersion"].contains(text)
}

@inline(never) private func check408(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 2 else { return false }
    return items.allSatisfy { check409($0) }
}

@inline(never) private func check406(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","fields"] as [String])) else { return false }
    guard let v2 = object["childID"], check407(v2) else { return false }
    guard let v3 = object["fields"], check408(v3) else { return false }
    return true
}

@inline(never) private func check405(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check406($0) }
}

@inline(never) private func check410(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 1048576
}

@inline(never) private func check400(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","sources","mappingVersion","predecessors","maximumBytes"] as [String])) else { return false }
    guard let v2 = object["kind"], check401(v2) else { return false }
    guard let v3 = object["sources"], check402(v3) else { return false }
    guard let v4 = object["mappingVersion"], check404(v4) else { return false }
    guard let v5 = object["predecessors"], check405(v5) else { return false }
    guard let v6 = object["maximumBytes"], check410(v6) else { return false }
    return true
}

@inline(never) private func check396(_ value: Any) -> Bool {
    return [check397(value) ? 1 : 0, check400(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check395(_ value: Any) -> Bool {
    return check396(value)
}

@inline(never) private func check411(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["GET","HEAD","POST","PUT","PATCH","DELETE"].contains(text)
}

@inline(never) private func check412(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check416(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "absent"
}

@inline(never) private func check415(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check416(v2) else { return false }
    return true
}

@inline(never) private func check418(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "version"
}

@inline(never) private func check421(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "fixed"
}

@inline(never) private func check422(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check420(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","value"] as [String])) else { return false }
    guard let v2 = object["kind"], check421(v2) else { return false }
    guard let v3 = object["value"], check422(v3) else { return false }
    return true
}

@inline(never) private func check424(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prior-result"
}

@inline(never) private func check425(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check426(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "writtenVersion"
}

@inline(never) private func check423(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","childID","field"] as [String])) else { return false }
    guard let v2 = object["kind"], check424(v2) else { return false }
    guard let v3 = object["childID"], check425(v3) else { return false }
    guard let v4 = object["field"], check426(v4) else { return false }
    return true
}

@inline(never) private func check419(_ value: Any) -> Bool {
    return [check420(value) ? 1 : 0, check423(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check417(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","version"] as [String])) else { return false }
    guard let v2 = object["kind"], check418(v2) else { return false }
    guard let v3 = object["version"], check419(v3) else { return false }
    return true
}

@inline(never) private func check414(_ value: Any) -> Bool {
    return [check415(value) ? 1 : 0, check417(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check413(_ value: Any) -> Bool {
    return check414(value)
}

@inline(never) private func check427(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check381(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["slotID","kind","target","sources","body","method","origin","precondition","parameterDigest"] as [String])) else { return false }
    guard let v2 = object["slotID"], check382(v2) else { return false }
    guard let v3 = object["kind"], check383(v3) else { return false }
    guard let v4 = object["target"], check384(v4) else { return false }
    guard let v5 = object["sources"], check393(v5) else { return false }
    guard let v6 = object["body"], check395(v6) else { return false }
    guard let v7 = object["method"], check411(v7) else { return false }
    guard let v8 = object["origin"], check412(v8) else { return false }
    guard let v9 = object["precondition"], check413(v9) else { return false }
    guard let v10 = object["parameterDigest"], check427(v10) else { return false }
    return true
}

@inline(never) private func check380(_ value: Any) -> Bool {
    return check381(value)
}

@inline(never) private func check379(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check380($0) }
}

@inline(never) private func check334(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["planID","operationID","integrationID","packageVersion","packageDigest","artifactDigest","installationID","installationEpoch","installationGeneration","accountID","bindingID","targetID","mappingVersion","remotePrecondition","resources","destinations","analysisID","analysisGeneration","inputDigest","comparisonDigest","resolutionID","resolutionDigest","effect","localCandidate","preparedContent","summary","losses","write","children"] as [String])) else { return false }
    guard let v2 = object["planID"], check335(v2) else { return false }
    guard let v3 = object["operationID"], check336(v3) else { return false }
    guard let v4 = object["integrationID"], check337(v4) else { return false }
    guard let v5 = object["packageVersion"], check338(v5) else { return false }
    guard let v6 = object["packageDigest"], check339(v6) else { return false }
    if let v = object["artifactDigest"], !check340(v) { return false }
    guard let v8 = object["installationID"], check341(v8) else { return false }
    guard let v9 = object["installationEpoch"], check342(v9) else { return false }
    guard let v10 = object["installationGeneration"], check343(v10) else { return false }
    if let v = object["accountID"], !check344(v) { return false }
    guard let v12 = object["bindingID"], check345(v12) else { return false }
    guard let v13 = object["targetID"], check346(v13) else { return false }
    guard let v14 = object["mappingVersion"], check347(v14) else { return false }
    guard let v15 = object["remotePrecondition"], check348(v15) else { return false }
    guard let v16 = object["resources"], check349(v16) else { return false }
    guard let v17 = object["destinations"], check351(v17) else { return false }
    guard let v18 = object["analysisID"], check353(v18) else { return false }
    guard let v19 = object["analysisGeneration"], check354(v19) else { return false }
    guard let v20 = object["inputDigest"], check355(v20) else { return false }
    guard let v21 = object["comparisonDigest"], check356(v21) else { return false }
    guard let v22 = object["resolutionID"], check357(v22) else { return false }
    guard let v23 = object["resolutionDigest"], check358(v23) else { return false }
    guard let v24 = object["effect"], check359(v24) else { return false }
    guard let v25 = object["localCandidate"], check360(v25) else { return false }
    guard let v26 = object["preparedContent"], check361(v26) else { return false }
    guard let v27 = object["summary"], check362(v27) else { return false }
    guard let v28 = object["losses"], check363(v28) else { return false }
    if let v = object["write"], !check365(v) { return false }
    if let v = object["children"], !check379(v) { return false }
    return true
}

@inline(never) private func check333(_ value: Any) -> Bool {
    return check334(value)
}

@inline(never) private func check331(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","plan"] as [String])) else { return false }
    guard let v2 = object["status"], check332(v2) else { return false }
    guard let v3 = object["plan"], check333(v3) else { return false }
    return true
}

@inline(never) private func check304(_ value: Any) -> Bool {
    return [check305(value) ? 1 : 0, check318(value) ? 1 : 0, check324(value) ? 1 : 0, check331(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check303(_ value: Any) -> Bool {
    return check304(value)
}

@inline(never) private func check288(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check289(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check290(v3) else { return false }
    guard let v4 = object["callID"], check291(v4) else { return false }
    guard let v5 = object["runID"], check292(v5) else { return false }
    guard let v6 = object["operationID"], check293(v6) else { return false }
    guard let v7 = object["integrationID"], check294(v7) else { return false }
    guard let v8 = object["packageVersion"], check295(v8) else { return false }
    guard let v9 = object["module"], check296(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check297(v10) else { return false }
    guard let v11 = object["cancellationID"], check298(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check299(v12) else { return false }
    guard let v13 = object["phase"], check301(v13) else { return false }
    guard let v14 = object["direction"], check302(v14) else { return false }
    guard let v15 = object["payload"], check303(v15) else { return false }
    return true
}

@inline(never) private func check287(_ value: Any) -> Bool {
    return check288(value)
}

@inline(never) private func check430(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check431(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check432(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check433(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check434(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check435(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check436(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check437(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "sync"
}

@inline(never) private func check438(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check439(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check441(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check440(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check441($0) }
}

@inline(never) private func check442(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "apply"
}

@inline(never) private func check443(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

@inline(never) private func check448(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check449(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check450(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check451(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check452(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check453(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check454(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check455(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check456(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check457(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check458(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check459(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check460(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check461(_ value: Any) -> Bool {
    return check277(value)
}

@inline(never) private func check463(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check462(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check463($0) }
}

@inline(never) private func check465(_ value: Any) -> Bool {
    return check40(value)
}

@inline(never) private func check464(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check465($0) }
}

@inline(never) private func check466(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check467(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

@inline(never) private func check468(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check469(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check470(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check471(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check472(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","local","remote","both"].contains(text)
}

@inline(never) private func check473(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check474(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check475(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 4096
}

@inline(never) private func check477(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check476(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check477($0) }
}

@inline(never) private func check478(_ value: Any) -> Bool {
    return check366(value)
}

@inline(never) private func check482(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check483(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check484(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create-document","update-document","upload-resource","attach-resource","update-title"].contains(text)
}

@inline(never) private func check485(_ value: Any) -> Bool {
    return check385(value)
}

@inline(never) private func check487(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check486(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check487($0) }
}

@inline(never) private func check488(_ value: Any) -> Bool {
    return check396(value)
}

@inline(never) private func check489(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["GET","HEAD","POST","PUT","PATCH","DELETE"].contains(text)
}

@inline(never) private func check490(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check491(_ value: Any) -> Bool {
    return check414(value)
}

@inline(never) private func check492(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check481(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["slotID","childID","kind","target","sources","body","method","origin","precondition","parameterDigest"] as [String])) else { return false }
    guard let v2 = object["slotID"], check482(v2) else { return false }
    guard let v3 = object["childID"], check483(v3) else { return false }
    guard let v4 = object["kind"], check484(v4) else { return false }
    guard let v5 = object["target"], check485(v5) else { return false }
    guard let v6 = object["sources"], check486(v6) else { return false }
    guard let v7 = object["body"], check488(v7) else { return false }
    guard let v8 = object["method"], check489(v8) else { return false }
    guard let v9 = object["origin"], check490(v9) else { return false }
    guard let v10 = object["precondition"], check491(v10) else { return false }
    guard let v11 = object["parameterDigest"], check492(v11) else { return false }
    return true
}

@inline(never) private func check480(_ value: Any) -> Bool {
    return check481(value)
}

@inline(never) private func check479(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check480($0) }
}

@inline(never) private func check447(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["planID","operationID","integrationID","packageVersion","packageDigest","artifactDigest","installationID","installationEpoch","installationGeneration","accountID","bindingID","targetID","mappingVersion","remotePrecondition","resources","destinations","analysisID","analysisGeneration","inputDigest","comparisonDigest","resolutionID","resolutionDigest","effect","localCandidate","preparedContent","summary","losses","write","children"] as [String])) else { return false }
    guard let v2 = object["planID"], check448(v2) else { return false }
    guard let v3 = object["operationID"], check449(v3) else { return false }
    guard let v4 = object["integrationID"], check450(v4) else { return false }
    guard let v5 = object["packageVersion"], check451(v5) else { return false }
    guard let v6 = object["packageDigest"], check452(v6) else { return false }
    if let v = object["artifactDigest"], !check453(v) { return false }
    guard let v8 = object["installationID"], check454(v8) else { return false }
    guard let v9 = object["installationEpoch"], check455(v9) else { return false }
    guard let v10 = object["installationGeneration"], check456(v10) else { return false }
    if let v = object["accountID"], !check457(v) { return false }
    guard let v12 = object["bindingID"], check458(v12) else { return false }
    guard let v13 = object["targetID"], check459(v13) else { return false }
    guard let v14 = object["mappingVersion"], check460(v14) else { return false }
    guard let v15 = object["remotePrecondition"], check461(v15) else { return false }
    guard let v16 = object["resources"], check462(v16) else { return false }
    guard let v17 = object["destinations"], check464(v17) else { return false }
    guard let v18 = object["analysisID"], check466(v18) else { return false }
    guard let v19 = object["analysisGeneration"], check467(v19) else { return false }
    guard let v20 = object["inputDigest"], check468(v20) else { return false }
    guard let v21 = object["comparisonDigest"], check469(v21) else { return false }
    guard let v22 = object["resolutionID"], check470(v22) else { return false }
    guard let v23 = object["resolutionDigest"], check471(v23) else { return false }
    guard let v24 = object["effect"], check472(v24) else { return false }
    guard let v25 = object["localCandidate"], check473(v25) else { return false }
    guard let v26 = object["preparedContent"], check474(v26) else { return false }
    guard let v27 = object["summary"], check475(v27) else { return false }
    guard let v28 = object["losses"], check476(v28) else { return false }
    if let v = object["write"], !check478(v) { return false }
    guard let v30 = object["children"], check479(v30) else { return false }
    return true
}

@inline(never) private func check446(_ value: Any) -> Bool {
    return check447(value)
}

@inline(never) private func check495(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check496(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check497(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check498(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create-document","update-document","upload-resource","attach-resource","update-title"].contains(text)
}

@inline(never) private func check501(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "fixed"
}

@inline(never) private func check502(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check500(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","id"] as [String])) else { return false }
    guard let v2 = object["kind"], check501(v2) else { return false }
    guard let v3 = object["id"], check502(v3) else { return false }
    return true
}

@inline(never) private func check499(_ value: Any) -> Bool {
    return check500(value)
}

@inline(never) private func check504(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check503(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check504($0) }
}

@inline(never) private func check505(_ value: Any) -> Bool {
    return check396(value)
}

@inline(never) private func check506(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["GET","HEAD","POST","PUT","PATCH","DELETE"].contains(text)
}

@inline(never) private func check507(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check508(_ value: Any) -> Bool {
    return check371(value)
}

@inline(never) private func check510(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check509(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check510($0) }
}

@inline(never) private func check494(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["slotID","childID","planDigest","kind","target","sources","body","method","origin","precondition","parentReceiptDigests"] as [String])) else { return false }
    guard let v2 = object["slotID"], check495(v2) else { return false }
    guard let v3 = object["childID"], check496(v3) else { return false }
    guard let v4 = object["planDigest"], check497(v4) else { return false }
    guard let v5 = object["kind"], check498(v5) else { return false }
    guard let v6 = object["target"], check499(v6) else { return false }
    guard let v7 = object["sources"], check503(v7) else { return false }
    guard let v8 = object["body"], check505(v8) else { return false }
    guard let v9 = object["method"], check506(v9) else { return false }
    guard let v10 = object["origin"], check507(v10) else { return false }
    guard let v11 = object["precondition"], check508(v11) else { return false }
    guard let v12 = object["parentReceiptDigests"], check509(v12) else { return false }
    return true
}

@inline(never) private func check493(_ value: Any) -> Bool {
    return check494(value)
}

@inline(never) private func check514(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check517(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check518(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check519(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check520(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check516(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["bindingID","childID","planDigest","resolvedParameterDigest"] as [String])) else { return false }
    guard let v2 = object["bindingID"], check517(v2) else { return false }
    guard let v3 = object["childID"], check518(v3) else { return false }
    guard let v4 = object["planDigest"], check519(v4) else { return false }
    guard let v5 = object["resolvedParameterDigest"], check520(v5) else { return false }
    return true
}

@inline(never) private func check515(_ value: Any) -> Bool {
    return check516(value)
}

@inline(never) private func check521(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "confirmed"
}

@inline(never) private func check522(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check523(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check524(_ value: Any) -> Bool {
    return check139(value)
}

@inline(never) private func check525(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check513(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","writeBinding","fact","remoteID","writtenVersion","reconciliation","observationDigest"] as [String])) else { return false }
    guard let v2 = object["childID"], check514(v2) else { return false }
    guard let v3 = object["writeBinding"], check515(v3) else { return false }
    guard let v4 = object["fact"], check521(v4) else { return false }
    if let v = object["remoteID"], !check522(v) { return false }
    if let v = object["writtenVersion"], !check523(v) { return false }
    if let v = object["reconciliation"], !check524(v) { return false }
    if let v = object["observationDigest"], !check525(v) { return false }
    return true
}

@inline(never) private func check512(_ value: Any) -> Bool {
    return check513(value)
}

@inline(never) private func check511(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check512($0) }
}

@inline(never) private func check445(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["plan","child","acceptedPredecessors"] as [String])) else { return false }
    guard let v2 = object["plan"], check446(v2) else { return false }
    guard let v3 = object["child"], check493(v3) else { return false }
    guard let v4 = object["acceptedPredecessors"], check511(v4) else { return false }
    return true
}

@inline(never) private func check444(_ value: Any) -> Bool {
    return check445(value)
}

@inline(never) private func check429(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check430(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check431(v3) else { return false }
    guard let v4 = object["callID"], check432(v4) else { return false }
    guard let v5 = object["runID"], check433(v5) else { return false }
    guard let v6 = object["operationID"], check434(v6) else { return false }
    guard let v7 = object["integrationID"], check435(v7) else { return false }
    guard let v8 = object["packageVersion"], check436(v8) else { return false }
    guard let v9 = object["module"], check437(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check438(v10) else { return false }
    guard let v11 = object["cancellationID"], check439(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check440(v12) else { return false }
    guard let v13 = object["phase"], check442(v13) else { return false }
    guard let v14 = object["direction"], check443(v14) else { return false }
    guard let v15 = object["payload"], check444(v15) else { return false }
    return true
}

@inline(never) private func check428(_ value: Any) -> Bool {
    return check429(value)
}

@inline(never) private func check528(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check529(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check530(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check531(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check532(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check533(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check534(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check535(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "sync"
}

@inline(never) private func check536(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check537(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check539(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check538(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check539($0) }
}

@inline(never) private func check540(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "apply"
}

@inline(never) private func check541(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

@inline(never) private func check544(_ value: Any) -> Bool {
    return check513(value)
}

@inline(never) private func check546(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check547(_ value: Any) -> Bool {
    return check516(value)
}

@inline(never) private func check548(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "unknown"
}

@inline(never) private func check549(_ value: Any) -> Bool {
    return check139(value)
}

@inline(never) private func check550(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check545(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","writeBinding","fact","reconciliation","observationDigest"] as [String])) else { return false }
    guard let v2 = object["childID"], check546(v2) else { return false }
    guard let v3 = object["writeBinding"], check547(v3) else { return false }
    guard let v4 = object["fact"], check548(v4) else { return false }
    if let v = object["reconciliation"], !check549(v) { return false }
    if let v = object["observationDigest"], !check550(v) { return false }
    return true
}

@inline(never) private func check552(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check553(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "not-written"
}

@inline(never) private func check554(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check551(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","fact","reason"] as [String])) else { return false }
    guard let v2 = object["childID"], check552(v2) else { return false }
    guard let v3 = object["fact"], check553(v3) else { return false }
    guard let v4 = object["reason"], check554(v4) else { return false }
    return true
}

@inline(never) private func check556(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check557(_ value: Any) -> Bool {
    return check516(value)
}

@inline(never) private func check558(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "not-written"
}

@inline(never) private func check559(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check560(_ value: Any) -> Bool {
    return check139(value)
}

@inline(never) private func check561(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check555(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","writeBinding","fact","reason","reconciliation","observationDigest"] as [String])) else { return false }
    guard let v2 = object["childID"], check556(v2) else { return false }
    guard let v3 = object["writeBinding"], check557(v3) else { return false }
    guard let v4 = object["fact"], check558(v4) else { return false }
    if let v = object["reason"], !check559(v) { return false }
    if let v = object["reconciliation"], !check560(v) { return false }
    if let v = object["observationDigest"], !check561(v) { return false }
    return true
}

@inline(never) private func check543(_ value: Any) -> Bool {
    return [check544(value) ? 1 : 0, check545(value) ? 1 : 0, check551(value) ? 1 : 0, check555(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check542(_ value: Any) -> Bool {
    return check543(value)
}

@inline(never) private func check527(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check528(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check529(v3) else { return false }
    guard let v4 = object["callID"], check530(v4) else { return false }
    guard let v5 = object["runID"], check531(v5) else { return false }
    guard let v6 = object["operationID"], check532(v6) else { return false }
    guard let v7 = object["integrationID"], check533(v7) else { return false }
    guard let v8 = object["packageVersion"], check534(v8) else { return false }
    guard let v9 = object["module"], check535(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check536(v10) else { return false }
    guard let v11 = object["cancellationID"], check537(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check538(v12) else { return false }
    guard let v13 = object["phase"], check540(v13) else { return false }
    guard let v14 = object["direction"], check541(v14) else { return false }
    guard let v15 = object["payload"], check542(v15) else { return false }
    return true
}

@inline(never) private func check526(_ value: Any) -> Bool {
    return check527(value)
}

@inline(never) private func check564(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check565(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check566(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check567(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check568(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check569(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check570(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check571(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "sync"
}

@inline(never) private func check572(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check573(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check575(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check574(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check575($0) }
}

@inline(never) private func check576(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "verify"
}

@inline(never) private func check577(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

@inline(never) private func check580(_ value: Any) -> Bool {
    return check447(value)
}

@inline(never) private func check585(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check586(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check587(_ value: Any) -> Bool {
    return check516(value)
}

@inline(never) private func check588(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "confirmed"
}

@inline(never) private func check584(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","parameterDigest","writeBinding","fact"] as [String])) else { return false }
    guard let v2 = object["childID"], check585(v2) else { return false }
    guard let v3 = object["parameterDigest"], check586(v3) else { return false }
    guard let v4 = object["writeBinding"], check587(v4) else { return false }
    guard let v5 = object["fact"], check588(v5) else { return false }
    return true
}

@inline(never) private func check590(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check591(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check592(_ value: Any) -> Bool {
    return check516(value)
}

@inline(never) private func check593(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "not-written"
}

@inline(never) private func check589(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","parameterDigest","writeBinding","fact"] as [String])) else { return false }
    guard let v2 = object["childID"], check590(v2) else { return false }
    guard let v3 = object["parameterDigest"], check591(v3) else { return false }
    guard let v4 = object["writeBinding"], check592(v4) else { return false }
    guard let v5 = object["fact"], check593(v5) else { return false }
    return true
}

@inline(never) private func check595(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check596(_ value: Any) -> Bool {
    return check217(value)
}

@inline(never) private func check597(_ value: Any) -> Bool {
    return check516(value)
}

@inline(never) private func check598(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "unknown"
}

@inline(never) private func check594(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","parameterDigest","writeBinding","fact"] as [String])) else { return false }
    guard let v2 = object["childID"], check595(v2) else { return false }
    guard let v3 = object["parameterDigest"], check596(v3) else { return false }
    guard let v4 = object["writeBinding"], check597(v4) else { return false }
    guard let v5 = object["fact"], check598(v5) else { return false }
    return true
}

@inline(never) private func check600(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check601(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "not-written"
}

@inline(never) private func check599(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","fact"] as [String])) else { return false }
    guard let v2 = object["childID"], check600(v2) else { return false }
    guard let v3 = object["fact"], check601(v3) else { return false }
    return true
}

@inline(never) private func check603(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check604(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "not-started"
}

@inline(never) private func check602(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","fact"] as [String])) else { return false }
    guard let v2 = object["childID"], check603(v2) else { return false }
    guard let v3 = object["fact"], check604(v3) else { return false }
    return true
}

@inline(never) private func check583(_ value: Any) -> Bool {
    return [check584(value) ? 1 : 0, check589(value) ? 1 : 0, check594(value) ? 1 : 0, check599(value) ? 1 : 0, check602(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check582(_ value: Any) -> Bool {
    return check583(value)
}

@inline(never) private func check581(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check582($0) }
}

@inline(never) private func check605(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["saved","failed","not-required"].contains(text)
}

@inline(never) private func check579(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["plan","childFacts","localSave"] as [String])) else { return false }
    guard let v2 = object["plan"], check580(v2) else { return false }
    guard let v3 = object["childFacts"], check581(v3) else { return false }
    guard let v4 = object["localSave"], check605(v4) else { return false }
    return true
}

@inline(never) private func check578(_ value: Any) -> Bool {
    return check579(value)
}

@inline(never) private func check563(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check564(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check565(v3) else { return false }
    guard let v4 = object["callID"], check566(v4) else { return false }
    guard let v5 = object["runID"], check567(v5) else { return false }
    guard let v6 = object["operationID"], check568(v6) else { return false }
    guard let v7 = object["integrationID"], check569(v7) else { return false }
    guard let v8 = object["packageVersion"], check570(v8) else { return false }
    guard let v9 = object["module"], check571(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check572(v10) else { return false }
    guard let v11 = object["cancellationID"], check573(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check574(v12) else { return false }
    guard let v13 = object["phase"], check576(v13) else { return false }
    guard let v14 = object["direction"], check577(v14) else { return false }
    guard let v15 = object["payload"], check578(v15) else { return false }
    return true
}

@inline(never) private func check562(_ value: Any) -> Bool {
    return check563(value)
}

@inline(never) private func check608(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check609(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check610(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check611(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check612(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check613(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check614(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check615(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "sync"
}

@inline(never) private func check616(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check617(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check619(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check618(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check619($0) }
}

@inline(never) private func check620(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "verify"
}

@inline(never) private func check621(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

@inline(never) private func check625(_ value: Any) -> Bool {
    return check583(value)
}

@inline(never) private func check624(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check625($0) }
}

@inline(never) private func check626(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["matches-plan","changed","missing","unknown"].contains(text)
}

@inline(never) private func check627(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check628(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check629(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check623(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childFacts","currentTarget","remoteID","observedVersion","remoteSnapshot"] as [String])) else { return false }
    guard let v2 = object["childFacts"], check624(v2) else { return false }
    guard let v3 = object["currentTarget"], check626(v3) else { return false }
    if let v = object["remoteID"], !check627(v) { return false }
    if let v = object["observedVersion"], !check628(v) { return false }
    if let v = object["remoteSnapshot"], !check629(v) { return false }
    return true
}

@inline(never) private func check622(_ value: Any) -> Bool {
    return check623(value)
}

@inline(never) private func check607(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences","phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check608(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check609(v3) else { return false }
    guard let v4 = object["callID"], check610(v4) else { return false }
    guard let v5 = object["runID"], check611(v5) else { return false }
    guard let v6 = object["operationID"], check612(v6) else { return false }
    guard let v7 = object["integrationID"], check613(v7) else { return false }
    guard let v8 = object["packageVersion"], check614(v8) else { return false }
    guard let v9 = object["module"], check615(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check616(v10) else { return false }
    guard let v11 = object["cancellationID"], check617(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check618(v12) else { return false }
    guard let v13 = object["phase"], check620(v13) else { return false }
    guard let v14 = object["direction"], check621(v14) else { return false }
    guard let v15 = object["payload"], check622(v15) else { return false }
    return true
}

@inline(never) private func check606(_ value: Any) -> Bool {
    return check607(value)
}

@inline(never) private func check0(_ value: Any) -> Bool {
    return [check1(value) ? 1 : 0, check43(value) ? 1 : 0, check95(value) ? 1 : 0, check115(value) ? 1 : 0, check150(value) ? 1 : 0, check171(value) ? 1 : 0, check194(value) ? 1 : 0, check287(value) ? 1 : 0, check428(value) ? 1 : 0, check526(value) ? 1 : 0, check562(value) ? 1 : 0, check606(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check632(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.readRange"
}

@inline(never) private func check633(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check634(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check635(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 32768
}

@inline(never) private func check631(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","reference","offset","length"] as [String])) else { return false }
    guard let v2 = object["service"], check632(v2) else { return false }
    guard let v3 = object["reference"], check633(v3) else { return false }
    guard let v4 = object["offset"], check634(v4) else { return false }
    guard let v5 = object["length"], check635(v5) else { return false }
    return true
}

@inline(never) private func check637(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.begin"
}

@inline(never) private func check638(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

@inline(never) private func check639(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check640(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check636(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","length","revision","source"] as [String])) else { return false }
    guard let v2 = object["service"], check637(v2) else { return false }
    guard let v3 = object["length"], check638(v3) else { return false }
    guard let v4 = object["revision"], check639(v4) else { return false }
    if let v = object["source"], !check640(v) { return false }
    return true
}

@inline(never) private func check642(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.append"
}

@inline(never) private func check643(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check644(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check646(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 0 && text.unicodeScalars.count <= 43692
}

@inline(never) private func check645(_ value: Any) -> Bool {
    return check646(value)
}

@inline(never) private func check641(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","uploadID","offset","bytes"] as [String])) else { return false }
    guard let v2 = object["service"], check642(v2) else { return false }
    guard let v3 = object["uploadID"], check643(v3) else { return false }
    guard let v4 = object["offset"], check644(v4) else { return false }
    guard let v5 = object["bytes"], check645(v5) else { return false }
    return true
}

@inline(never) private func check648(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.commit"
}

@inline(never) private func check649(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check647(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","uploadID"] as [String])) else { return false }
    guard let v2 = object["service"], check648(v2) else { return false }
    guard let v3 = object["uploadID"], check649(v3) else { return false }
    return true
}

@inline(never) private func check651(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "http"
}

@inline(never) private func check652(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check653(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["GET","HEAD","POST","PUT","PATCH","DELETE"].contains(text)
}

@inline(never) private func check657(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 128
}

@inline(never) private func check658(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 0 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check656(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["name","value"] as [String])) else { return false }
    guard let v2 = object["name"], check657(v2) else { return false }
    guard let v3 = object["value"], check658(v3) else { return false }
    return true
}

@inline(never) private func check655(_ value: Any) -> Bool {
    return check656(value)
}

@inline(never) private func check654(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 16 else { return false }
    return items.allSatisfy { check655($0) }
}

@inline(never) private func check659(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check660(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check650(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","url","method","headers","body","childID"] as [String])) else { return false }
    guard let v2 = object["service"], check651(v2) else { return false }
    guard let v3 = object["url"], check652(v3) else { return false }
    guard let v4 = object["method"], check653(v4) else { return false }
    guard let v5 = object["headers"], check654(v5) else { return false }
    if let v = object["body"], !check659(v) { return false }
    if let v = object["childID"], !check660(v) { return false }
    return true
}

@inline(never) private func check662(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "checkCancelled"
}

@inline(never) private func check661(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service"] as [String])) else { return false }
    guard let v2 = object["service"], check662(v2) else { return false }
    return true
}

@inline(never) private func check630(_ value: Any) -> Bool {
    return [check631(value) ? 1 : 0, check636(value) ? 1 : 0, check641(value) ? 1 : 0, check647(value) ? 1 : 0, check650(value) ? 1 : 0, check661(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check665(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

@inline(never) private func check666(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.readRange"
}

@inline(never) private func check667(_ value: Any) -> Bool {
    return check646(value)
}

@inline(never) private func check668(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

@inline(never) private func check664(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","bytes","totalBytes"] as [String])) else { return false }
    guard let v2 = object["status"], check665(v2) else { return false }
    guard let v3 = object["service"], check666(v3) else { return false }
    guard let v4 = object["bytes"], check667(v4) else { return false }
    guard let v5 = object["totalBytes"], check668(v5) else { return false }
    return true
}

@inline(never) private func check670(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

@inline(never) private func check671(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.begin"
}

@inline(never) private func check672(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check669(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","uploadID"] as [String])) else { return false }
    guard let v2 = object["status"], check670(v2) else { return false }
    guard let v3 = object["service"], check671(v3) else { return false }
    guard let v4 = object["uploadID"], check672(v4) else { return false }
    return true
}

@inline(never) private func check674(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

@inline(never) private func check675(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.append"
}

@inline(never) private func check673(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service"] as [String])) else { return false }
    guard let v2 = object["status"], check674(v2) else { return false }
    guard let v3 = object["service"], check675(v3) else { return false }
    return true
}

@inline(never) private func check677(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

@inline(never) private func check678(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.commit"
}

@inline(never) private func check679(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check676(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","reference"] as [String])) else { return false }
    guard let v2 = object["status"], check677(v2) else { return false }
    guard let v3 = object["service"], check678(v3) else { return false }
    guard let v4 = object["reference"], check679(v4) else { return false }
    return true
}

@inline(never) private func check681(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

@inline(never) private func check682(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "http"
}

@inline(never) private func check683(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["response","rejected","cancelled","timedOut","failed"].contains(text)
}

@inline(never) private func check684(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["notStarted","possiblySent"].contains(text)
}

@inline(never) private func check685(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 100 && d <= 599
}

@inline(never) private func check689(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["content-type","etag","last-modified","retry-after","x-operation-id"].contains(text)
}

@inline(never) private func check690(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 0 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check688(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["name","value"] as [String])) else { return false }
    guard let v2 = object["name"], check689(v2) else { return false }
    guard let v3 = object["value"], check690(v3) else { return false }
    return true
}

@inline(never) private func check687(_ value: Any) -> Bool {
    return check688(value)
}

@inline(never) private func check686(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 16 else { return false }
    return items.allSatisfy { check687($0) }
}

@inline(never) private func check691(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check692(_ value: Any) -> Bool {
    return check516(value)
}

@inline(never) private func check680(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","result","sendState","httpStatus","headers","body","writeBinding"] as [String])) else { return false }
    guard let v2 = object["status"], check681(v2) else { return false }
    guard let v3 = object["service"], check682(v3) else { return false }
    guard let v4 = object["result"], check683(v4) else { return false }
    guard let v5 = object["sendState"], check684(v5) else { return false }
    if let v = object["httpStatus"], !check685(v) { return false }
    guard let v7 = object["headers"], check686(v7) else { return false }
    if let v = object["body"], !check691(v) { return false }
    if let v = object["writeBinding"], !check692(v) { return false }
    return true
}

@inline(never) private func check694(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

@inline(never) private func check695(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "checkCancelled"
}

@inline(never) private func check693(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service"] as [String])) else { return false }
    guard let v2 = object["status"], check694(v2) else { return false }
    guard let v3 = object["service"], check695(v3) else { return false }
    return true
}

@inline(never) private func check697(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "error"
}

@inline(never) private func check698(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["invalid-input","unauthorized","cancelled","expired","budget","unavailable"].contains(text)
}

@inline(never) private func check696(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","code"] as [String])) else { return false }
    guard let v2 = object["status"], check697(v2) else { return false }
    guard let v3 = object["code"], check698(v3) else { return false }
    return true
}

@inline(never) private func check663(_ value: Any) -> Bool {
    return [check664(value) ? 1 : 0, check669(value) ? 1 : 0, check673(value) ? 1 : 0, check676(value) ? 1 : 0, check680(value) ? 1 : 0, check693(value) ? 1 : 0, check696(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check702(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check703(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check704(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check705(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check706(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check707(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check708(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check709(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check710(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "configuration.validate"
}

@inline(never) private func check717(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check718(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check716(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","value"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check717(v2) else { return false }
    guard let v3 = object["value"], check718(v3) else { return false }
    return true
}

@inline(never) private func check720(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check721(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

@inline(never) private func check719(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","value"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check720(v2) else { return false }
    guard let v3 = object["value"], check721(v3) else { return false }
    return true
}

@inline(never) private func check715(_ value: Any) -> Bool {
    return [check716(value) ? 1 : 0, check719(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check714(_ value: Any) -> Bool {
    return check715(value)
}

@inline(never) private func check713(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check714($0) }
}

@inline(never) private func check722(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check712(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["values","accountID"] as [String])) else { return false }
    guard let v2 = object["values"], check713(v2) else { return false }
    if let v = object["accountID"], !check722(v) { return false }
    return true
}

@inline(never) private func check711(_ value: Any) -> Bool {
    return check712(value)
}

@inline(never) private func check723(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check724(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check726(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check725(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check726($0) }
}

@inline(never) private func check701(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check702(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check703(v3) else { return false }
    guard let v4 = object["requestID"], check704(v4) else { return false }
    guard let v5 = object["generation"], check705(v5) else { return false }
    guard let v6 = object["installationID"], check706(v6) else { return false }
    guard let v7 = object["installationGeneration"], check707(v7) else { return false }
    guard let v8 = object["integrationID"], check708(v8) else { return false }
    guard let v9 = object["packageVersion"], check709(v9) else { return false }
    guard let v10 = object["provider"], check710(v10) else { return false }
    guard let v11 = object["payload"], check711(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check723(v12) else { return false }
    guard let v13 = object["cancellationID"], check724(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check725(v14) else { return false }
    return true
}

@inline(never) private func check700(_ value: Any) -> Bool {
    return check701(value)
}

@inline(never) private func check729(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check730(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check731(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check732(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check733(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check734(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check735(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check736(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check737(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "account.resolve"
}

@inline(never) private func check740(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check741(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check739(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["accountID","methodID"] as [String])) else { return false }
    guard let v2 = object["accountID"], check740(v2) else { return false }
    guard let v3 = object["methodID"], check741(v3) else { return false }
    return true
}

@inline(never) private func check738(_ value: Any) -> Bool {
    return check739(value)
}

@inline(never) private func check742(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check743(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check745(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check744(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check745($0) }
}

@inline(never) private func check728(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check729(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check730(v3) else { return false }
    guard let v4 = object["requestID"], check731(v4) else { return false }
    guard let v5 = object["generation"], check732(v5) else { return false }
    guard let v6 = object["installationID"], check733(v6) else { return false }
    guard let v7 = object["installationGeneration"], check734(v7) else { return false }
    guard let v8 = object["integrationID"], check735(v8) else { return false }
    guard let v9 = object["packageVersion"], check736(v9) else { return false }
    guard let v10 = object["provider"], check737(v10) else { return false }
    guard let v11 = object["payload"], check738(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check742(v12) else { return false }
    guard let v13 = object["cancellationID"], check743(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check744(v14) else { return false }
    return true
}

@inline(never) private func check727(_ value: Any) -> Bool {
    return check728(value)
}

@inline(never) private func check748(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check749(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check750(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check751(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check752(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check753(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check754(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check755(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check756(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "locations.query"
}

@inline(never) private func check759(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check761(_ value: Any) -> Bool {
    return check715(value)
}

@inline(never) private func check760(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check761($0) }
}

@inline(never) private func check762(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check763(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check764(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check765(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check758(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","values","accountID","search","parentID","cursor"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check759(v2) else { return false }
    guard let v3 = object["values"], check760(v3) else { return false }
    if let v = object["accountID"], !check762(v) { return false }
    if let v = object["search"], !check763(v) { return false }
    if let v = object["parentID"], !check764(v) { return false }
    if let v = object["cursor"], !check765(v) { return false }
    return true
}

@inline(never) private func check757(_ value: Any) -> Bool {
    return check758(value)
}

@inline(never) private func check766(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check767(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check769(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check768(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check769($0) }
}

@inline(never) private func check747(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check748(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check749(v3) else { return false }
    guard let v4 = object["requestID"], check750(v4) else { return false }
    guard let v5 = object["generation"], check751(v5) else { return false }
    guard let v6 = object["installationID"], check752(v6) else { return false }
    guard let v7 = object["installationGeneration"], check753(v7) else { return false }
    guard let v8 = object["integrationID"], check754(v8) else { return false }
    guard let v9 = object["packageVersion"], check755(v9) else { return false }
    guard let v10 = object["provider"], check756(v10) else { return false }
    guard let v11 = object["payload"], check757(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check766(v12) else { return false }
    guard let v13 = object["cancellationID"], check767(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check768(v14) else { return false }
    return true
}

@inline(never) private func check746(_ value: Any) -> Bool {
    return check747(value)
}

@inline(never) private func check772(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check773(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check774(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check775(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check776(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check777(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check778(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check779(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check780(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "remote.read"
}

@inline(never) private func check783(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check785(_ value: Any) -> Bool {
    return check715(value)
}

@inline(never) private func check784(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check785($0) }
}

@inline(never) private func check786(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check787(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check782(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["targetID","values","accountID","expectedRevision"] as [String])) else { return false }
    guard let v2 = object["targetID"], check783(v2) else { return false }
    guard let v3 = object["values"], check784(v3) else { return false }
    if let v = object["accountID"], !check786(v) { return false }
    if let v = object["expectedRevision"], !check787(v) { return false }
    return true
}

@inline(never) private func check781(_ value: Any) -> Bool {
    return check782(value)
}

@inline(never) private func check788(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check789(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check791(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check790(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check791($0) }
}

@inline(never) private func check771(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check772(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check773(v3) else { return false }
    guard let v4 = object["requestID"], check774(v4) else { return false }
    guard let v5 = object["generation"], check775(v5) else { return false }
    guard let v6 = object["installationID"], check776(v6) else { return false }
    guard let v7 = object["installationGeneration"], check777(v7) else { return false }
    guard let v8 = object["integrationID"], check778(v8) else { return false }
    guard let v9 = object["packageVersion"], check779(v9) else { return false }
    guard let v10 = object["provider"], check780(v10) else { return false }
    guard let v11 = object["payload"], check781(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check788(v12) else { return false }
    guard let v13 = object["cancellationID"], check789(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check790(v14) else { return false }
    return true
}

@inline(never) private func check770(_ value: Any) -> Bool {
    return check771(value)
}

@inline(never) private func check699(_ value: Any) -> Bool {
    return [check700(value) ? 1 : 0, check727(value) ? 1 : 0, check746(value) ? 1 : 0, check770(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check795(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check796(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check797(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check798(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check799(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check800(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check801(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check802(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check803(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "configuration.validate"
}

@inline(never) private func check809(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check810(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["required","invalid","unavailable","permission-denied"].contains(text)
}

@inline(never) private func check811(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check808(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","code","message"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check809(v2) else { return false }
    guard let v3 = object["code"], check810(v3) else { return false }
    guard let v4 = object["message"], check811(v4) else { return false }
    return true
}

@inline(never) private func check807(_ value: Any) -> Bool {
    return check808(value)
}

@inline(never) private func check806(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check807($0) }
}

@inline(never) private func check805(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["errors"] as [String])) else { return false }
    guard let v2 = object["errors"], check806(v2) else { return false }
    return true
}

@inline(never) private func check804(_ value: Any) -> Bool {
    return check805(value)
}

@inline(never) private func check794(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check795(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check796(v3) else { return false }
    guard let v4 = object["requestID"], check797(v4) else { return false }
    guard let v5 = object["generation"], check798(v5) else { return false }
    guard let v6 = object["installationID"], check799(v6) else { return false }
    guard let v7 = object["installationGeneration"], check800(v7) else { return false }
    guard let v8 = object["integrationID"], check801(v8) else { return false }
    guard let v9 = object["packageVersion"], check802(v9) else { return false }
    guard let v10 = object["provider"], check803(v10) else { return false }
    guard let v11 = object["payload"], check804(v11) else { return false }
    return true
}

@inline(never) private func check793(_ value: Any) -> Bool {
    return check794(value)
}

@inline(never) private func check814(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check815(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check816(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check817(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check818(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check819(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check820(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check821(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check822(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "account.resolve"
}

@inline(never) private func check827(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "connected"
}

@inline(never) private func check828(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check829(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check826(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","subjectID","displayName"] as [String])) else { return false }
    guard let v2 = object["status"], check827(v2) else { return false }
    guard let v3 = object["subjectID"], check828(v3) else { return false }
    guard let v4 = object["displayName"], check829(v4) else { return false }
    return true
}

@inline(never) private func check825(_ value: Any) -> Bool {
    return check826(value)
}

@inline(never) private func check832(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "unavailable"
}

@inline(never) private func check833(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["not-found","permission-denied","authentication-required","unsupported","changed"].contains(text)
}

@inline(never) private func check831(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check832(v2) else { return false }
    guard let v3 = object["reason"], check833(v3) else { return false }
    return true
}

@inline(never) private func check830(_ value: Any) -> Bool {
    return check831(value)
}

@inline(never) private func check824(_ value: Any) -> Bool {
    return [check825(value) ? 1 : 0, check830(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check823(_ value: Any) -> Bool {
    return check824(value)
}

@inline(never) private func check813(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check814(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check815(v3) else { return false }
    guard let v4 = object["requestID"], check816(v4) else { return false }
    guard let v5 = object["generation"], check817(v5) else { return false }
    guard let v6 = object["installationID"], check818(v6) else { return false }
    guard let v7 = object["installationGeneration"], check819(v7) else { return false }
    guard let v8 = object["integrationID"], check820(v8) else { return false }
    guard let v9 = object["packageVersion"], check821(v9) else { return false }
    guard let v10 = object["provider"], check822(v10) else { return false }
    guard let v11 = object["payload"], check823(v11) else { return false }
    return true
}

@inline(never) private func check812(_ value: Any) -> Bool {
    return check813(value)
}

@inline(never) private func check836(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check837(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check838(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check839(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check840(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check841(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check842(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check843(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check844(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "locations.query"
}

@inline(never) private func check850(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check851(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check852(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check853(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

@inline(never) private func check854(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

@inline(never) private func check855(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

@inline(never) private func check849(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","name","description","expandable","selectable","unavailableReason"] as [String])) else { return false }
    guard let v2 = object["id"], check850(v2) else { return false }
    guard let v3 = object["name"], check851(v3) else { return false }
    if let v = object["description"], !check852(v) { return false }
    guard let v5 = object["expandable"], check853(v5) else { return false }
    guard let v6 = object["selectable"], check854(v6) else { return false }
    if let v = object["unavailableReason"], !check855(v) { return false }
    return true
}

@inline(never) private func check848(_ value: Any) -> Bool {
    return check849(value)
}

@inline(never) private func check847(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 100 else { return false }
    return items.allSatisfy { check848($0) }
}

@inline(never) private func check856(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check846(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["items","nextCursor"] as [String])) else { return false }
    guard let v2 = object["items"], check847(v2) else { return false }
    if let v = object["nextCursor"], !check856(v) { return false }
    return true
}

@inline(never) private func check845(_ value: Any) -> Bool {
    return check846(value)
}

@inline(never) private func check835(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check836(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check837(v3) else { return false }
    guard let v4 = object["requestID"], check838(v4) else { return false }
    guard let v5 = object["generation"], check839(v5) else { return false }
    guard let v6 = object["installationID"], check840(v6) else { return false }
    guard let v7 = object["installationGeneration"], check841(v7) else { return false }
    guard let v8 = object["integrationID"], check842(v8) else { return false }
    guard let v9 = object["packageVersion"], check843(v9) else { return false }
    guard let v10 = object["provider"], check844(v10) else { return false }
    guard let v11 = object["payload"], check845(v11) else { return false }
    return true
}

@inline(never) private func check834(_ value: Any) -> Bool {
    return check835(value)
}

@inline(never) private func check859(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check860(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

@inline(never) private func check861(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check862(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check863(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check864(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

@inline(never) private func check865(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check866(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check867(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "remote.read"
}

@inline(never) private func check872(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "snapshot"
}

@inline(never) private func check873(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check874(_ value: Any) -> Bool {
    return check11(value)
}

@inline(never) private func check875(_ value: Any) -> Bool {
    return check22(value)
}

@inline(never) private func check871(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","remoteID","revision","content"] as [String])) else { return false }
    guard let v2 = object["status"], check872(v2) else { return false }
    guard let v3 = object["remoteID"], check873(v3) else { return false }
    guard let v4 = object["revision"], check874(v4) else { return false }
    guard let v5 = object["content"], check875(v5) else { return false }
    return true
}

@inline(never) private func check870(_ value: Any) -> Bool {
    return check871(value)
}

@inline(never) private func check876(_ value: Any) -> Bool {
    return check831(value)
}

@inline(never) private func check869(_ value: Any) -> Bool {
    return [check870(value) ? 1 : 0, check876(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check868(_ value: Any) -> Bool {
    return check869(value)
}

@inline(never) private func check858(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check859(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check860(v3) else { return false }
    guard let v4 = object["requestID"], check861(v4) else { return false }
    guard let v5 = object["generation"], check862(v5) else { return false }
    guard let v6 = object["installationID"], check863(v6) else { return false }
    guard let v7 = object["installationGeneration"], check864(v7) else { return false }
    guard let v8 = object["integrationID"], check865(v8) else { return false }
    guard let v9 = object["packageVersion"], check866(v9) else { return false }
    guard let v10 = object["provider"], check867(v10) else { return false }
    guard let v11 = object["payload"], check868(v11) else { return false }
    return true
}

@inline(never) private func check857(_ value: Any) -> Bool {
    return check858(value)
}

@inline(never) private func check792(_ value: Any) -> Bool {
    return [check793(value) ? 1 : 0, check812(value) ? 1 : 0, check834(value) ? 1 : 0, check857(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check878(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","host-account"].contains(text)
}

@inline(never) private func check880(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check879(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check880($0) }
}

@inline(never) private func check888(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check889(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

@inline(never) private func check890(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check891(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

@inline(never) private func check893(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check892(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check893($0) }
}

@inline(never) private func check894(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "text"
}

@inline(never) private func check895(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check887(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default"] as [String])) else { return false }
    guard let v2 = object["id"], check888(v2) else { return false }
    guard let v3 = object["role"], check889(v3) else { return false }
    guard let v4 = object["label"], check890(v4) else { return false }
    guard let v5 = object["required"], check891(v5) else { return false }
    if let v = object["dependsOn"], !check892(v) { return false }
    guard let v7 = object["kind"], check894(v7) else { return false }
    if let v = object["default"], !check895(v) { return false }
    return true
}

@inline(never) private func check886(_ value: Any) -> Bool {
    return check887(value)
}

@inline(never) private func check898(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check899(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

@inline(never) private func check900(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check901(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

@inline(never) private func check903(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check902(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check903($0) }
}

@inline(never) private func check904(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "url"
}

@inline(never) private func check905(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check897(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default"] as [String])) else { return false }
    guard let v2 = object["id"], check898(v2) else { return false }
    guard let v3 = object["role"], check899(v3) else { return false }
    guard let v4 = object["label"], check900(v4) else { return false }
    guard let v5 = object["required"], check901(v5) else { return false }
    if let v = object["dependsOn"], !check902(v) { return false }
    guard let v7 = object["kind"], check904(v7) else { return false }
    if let v = object["default"], !check905(v) { return false }
    return true
}

@inline(never) private func check896(_ value: Any) -> Bool {
    return check897(value)
}

@inline(never) private func check908(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check909(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

@inline(never) private func check910(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check911(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

@inline(never) private func check913(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check912(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check913($0) }
}

@inline(never) private func check914(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "choice"
}

@inline(never) private func check915(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check919(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check920(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check918(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["value","label"] as [String])) else { return false }
    guard let v2 = object["value"], check919(v2) else { return false }
    guard let v3 = object["label"], check920(v3) else { return false }
    return true
}

@inline(never) private func check917(_ value: Any) -> Bool {
    return check918(value)
}

@inline(never) private func check916(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 64 else { return false }
    return items.allSatisfy { check917($0) }
}

@inline(never) private func check907(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default","options"] as [String])) else { return false }
    guard let v2 = object["id"], check908(v2) else { return false }
    guard let v3 = object["role"], check909(v3) else { return false }
    guard let v4 = object["label"], check910(v4) else { return false }
    guard let v5 = object["required"], check911(v5) else { return false }
    if let v = object["dependsOn"], !check912(v) { return false }
    guard let v7 = object["kind"], check914(v7) else { return false }
    if let v = object["default"], !check915(v) { return false }
    guard let v9 = object["options"], check916(v9) else { return false }
    return true
}

@inline(never) private func check906(_ value: Any) -> Bool {
    return check907(value)
}

@inline(never) private func check923(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check924(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

@inline(never) private func check925(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check926(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

@inline(never) private func check928(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check927(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check928($0) }
}

@inline(never) private func check929(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "boolean"
}

@inline(never) private func check930(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

@inline(never) private func check922(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default"] as [String])) else { return false }
    guard let v2 = object["id"], check923(v2) else { return false }
    guard let v3 = object["role"], check924(v3) else { return false }
    guard let v4 = object["label"], check925(v4) else { return false }
    guard let v5 = object["required"], check926(v5) else { return false }
    if let v = object["dependsOn"], !check927(v) { return false }
    guard let v7 = object["kind"], check929(v7) else { return false }
    if let v = object["default"], !check930(v) { return false }
    return true
}

@inline(never) private func check921(_ value: Any) -> Bool {
    return check922(value)
}

@inline(never) private func check933(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check934(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

@inline(never) private func check935(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check936(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

@inline(never) private func check938(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check937(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check938($0) }
}

@inline(never) private func check939(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "location"
}

@inline(never) private func check932(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind"] as [String])) else { return false }
    guard let v2 = object["id"], check933(v2) else { return false }
    guard let v3 = object["role"], check934(v3) else { return false }
    guard let v4 = object["label"], check935(v4) else { return false }
    guard let v5 = object["required"], check936(v5) else { return false }
    if let v = object["dependsOn"], !check937(v) { return false }
    guard let v7 = object["kind"], check939(v7) else { return false }
    return true
}

@inline(never) private func check931(_ value: Any) -> Bool {
    return check932(value)
}

@inline(never) private func check885(_ value: Any) -> Bool {
    return [check886(value) ? 1 : 0, check896(value) ? 1 : 0, check906(value) ? 1 : 0, check921(value) ? 1 : 0, check931(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check884(_ value: Any) -> Bool {
    return check885(value)
}

@inline(never) private func check883(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check884($0) }
}

@inline(never) private func check882(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fields"] as [String])) else { return false }
    guard let v2 = object["fields"], check883(v2) else { return false }
    return true
}

@inline(never) private func check881(_ value: Any) -> Bool {
    return check882(value)
}

@inline(never) private func check946(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check947(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "bearer-token"
}

@inline(never) private func check948(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check945(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","kind","label"] as [String])) else { return false }
    guard let v2 = object["id"], check946(v2) else { return false }
    guard let v3 = object["kind"], check947(v3) else { return false }
    guard let v4 = object["label"], check948(v4) else { return false }
    return true
}

@inline(never) private func check944(_ value: Any) -> Bool {
    return check945(value)
}

@inline(never) private func check951(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check952(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "oauth2"
}

@inline(never) private func check953(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check954(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check955(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check956(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

@inline(never) private func check958(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check957(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check958($0) }
}

@inline(never) private func check959(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["form","json"].contains(text)
}

@inline(never) private func check960(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","body","basic"].contains(text)
}

@inline(never) private func check961(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "S256"
}

@inline(never) private func check962(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["public-client","user-application"].contains(text)
}

@inline(never) private func check963(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check950(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","kind","label","authorizationEndpoint","tokenEndpoint","refreshEndpoint","scopes","tokenRequestEncoding","clientAuthentication","pkce","clientConfiguration","clientID"] as [String])) else { return false }
    guard let v2 = object["id"], check951(v2) else { return false }
    guard let v3 = object["kind"], check952(v3) else { return false }
    guard let v4 = object["label"], check953(v4) else { return false }
    guard let v5 = object["authorizationEndpoint"], check954(v5) else { return false }
    guard let v6 = object["tokenEndpoint"], check955(v6) else { return false }
    if let v = object["refreshEndpoint"], !check956(v) { return false }
    guard let v8 = object["scopes"], check957(v8) else { return false }
    guard let v9 = object["tokenRequestEncoding"], check959(v9) else { return false }
    guard let v10 = object["clientAuthentication"], check960(v10) else { return false }
    guard let v11 = object["pkce"], check961(v11) else { return false }
    guard let v12 = object["clientConfiguration"], check962(v12) else { return false }
    if let v = object["clientID"], !check963(v) { return false }
    return true
}

@inline(never) private func check949(_ value: Any) -> Bool {
    return check950(value)
}

@inline(never) private func check966(_ value: Any) -> Bool {
    return check6(value)
}

@inline(never) private func check967(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "host-platform"
}

@inline(never) private func check968(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check969(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["google","feishu"].contains(text)
}

@inline(never) private func check970(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["browser-pkce","device-registration"].contains(text)
}

@inline(never) private func check972(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

@inline(never) private func check971(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check972($0) }
}

@inline(never) private func check965(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","kind","label","provider","flow","scopes"] as [String])) else { return false }
    guard let v2 = object["id"], check966(v2) else { return false }
    guard let v3 = object["kind"], check967(v3) else { return false }
    guard let v4 = object["label"], check968(v4) else { return false }
    guard let v5 = object["provider"], check969(v5) else { return false }
    guard let v6 = object["flow"], check970(v6) else { return false }
    guard let v7 = object["scopes"], check971(v7) else { return false }
    return true
}

@inline(never) private func check964(_ value: Any) -> Bool {
    return check965(value)
}

@inline(never) private func check943(_ value: Any) -> Bool {
    return [check944(value) ? 1 : 0, check949(value) ? 1 : 0, check964(value) ? 1 : 0].reduce(0, +) == 1
}

@inline(never) private func check942(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 8 else { return false }
    return items.allSatisfy { check943($0) }
}

@inline(never) private func check941(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["methods"] as [String])) else { return false }
    guard let v2 = object["methods"], check942(v2) else { return false }
    return true
}

@inline(never) private func check940(_ value: Any) -> Bool {
    return check941(value)
}

@inline(never) private func check877(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["authentication","networkOrigins","configuration","account"] as [String])) else { return false }
    guard let v2 = object["authentication"], check878(v2) else { return false }
    guard let v3 = object["networkOrigins"], check879(v3) else { return false }
    if let v = object["configuration"], !check881(v) { return false }
    if let v = object["account"], !check940(v) { return false }
    return true
}
