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
        guard let object = try wireJSONObject(data) as? [String: Any], check194(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedHostServiceResponse {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check226(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedProviderRequest {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check261(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedProviderResponse {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check354(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedProviderDeclarations {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check439(object), validProviderDeclarationSemantics(object) else { throw ProtocolValidationError.invalidEnvelope }
        self.json = object
    }
}

private func providerHTTPSOrigin(_ endpoint: String) -> String? {
    let pattern = #"^(https://[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?(?::[1-9][0-9]{0,4})?)(/[^?#\\]*)?$"#
    let expression = try! NSRegularExpression(pattern: pattern)
    let text = endpoint as NSString
    guard let match = expression.firstMatch(in: endpoint, range: NSRange(location: 0, length: text.length)), match.range.length == text.length else { return nil }
    // 与 ECMAScript 的空白集合一致，不能让行尾锚点放过尾随换行。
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
        // 标识符按原始 UTF8 比较，不能用 Swift String 的规范等价合并不同 ID。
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
    }
    return true
}

private func check3(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check4(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check6(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check5(_ value: Any) -> Bool {
    return check6(value)
}

private func check7(_ value: Any) -> Bool {
    return check6(value)
}

private func check8(_ value: Any) -> Bool {
    return check6(value)
}

private func check9(_ value: Any) -> Bool {
    return check6(value)
}

private func check11(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 128
}

private func check10(_ value: Any) -> Bool {
    return check11(value)
}

private func check12(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

private func check13(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check14(_ value: Any) -> Bool {
    return check6(value)
}

private func check16(_ value: Any) -> Bool {
    return check6(value)
}

private func check15(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check16($0) }
}

private func check17(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prepare"
}

private func check18(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

private func check23(_ value: Any) -> Bool {
    return check6(value)
}

private func check24(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 128
}

private func check25(_ value: Any) -> Bool {
    return check11(value)
}

private func check22(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["handle","digest","revision"] as [String])) else { return false }
    guard let v2 = object["handle"], check23(v2) else { return false }
    guard let v3 = object["digest"], check24(v3) else { return false }
    guard let v4 = object["revision"], check25(v4) else { return false }
    return true
}

private func check21(_ value: Any) -> Bool {
    return check22(value)
}

private func check26(_ value: Any) -> Bool {
    return check6(value)
}

private func check27(_ value: Any) -> Bool {
    return check6(value)
}

private func check28(_ value: Any) -> Bool {
    return check11(value)
}

private func check31(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "absent"
}

private func check30(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check31(v2) else { return false }
    return true
}

private func check33(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "version"
}

private func check34(_ value: Any) -> Bool {
    return check11(value)
}

private func check32(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","version"] as [String])) else { return false }
    guard let v2 = object["kind"], check33(v2) else { return false }
    guard let v3 = object["version"], check34(v3) else { return false }
    return true
}

private func check29(_ value: Any) -> Bool {
    return [check30(value) ? 1 : 0, check32(value) ? 1 : 0].reduce(0, +) == 1
}

private func check35(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","approved-handles"].contains(text)
}

private func check37(_ value: Any) -> Bool {
    return check22(value)
}

private func check36(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check37($0) }
}

private func check41(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check42(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["content","resource"].contains(text)
}

private func check40(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["origin","purpose"] as [String])) else { return false }
    guard let v2 = object["origin"], check41(v2) else { return false }
    guard let v3 = object["purpose"], check42(v3) else { return false }
    return true
}

private func check39(_ value: Any) -> Bool {
    return check40(value)
}

private func check38(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check39($0) }
}

private func check20(_ value: Any) -> Bool {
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

private func check19(_ value: Any) -> Bool {
    return check20(value)
}

private func check2(_ value: Any) -> Bool {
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

private func check1(_ value: Any) -> Bool {
    return check2(value)
}

private func check45(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check46(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check47(_ value: Any) -> Bool {
    return check6(value)
}

private func check48(_ value: Any) -> Bool {
    return check6(value)
}

private func check49(_ value: Any) -> Bool {
    return check6(value)
}

private func check50(_ value: Any) -> Bool {
    return check6(value)
}

private func check51(_ value: Any) -> Bool {
    return check11(value)
}

private func check52(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

private func check53(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check54(_ value: Any) -> Bool {
    return check6(value)
}

private func check56(_ value: Any) -> Bool {
    return check6(value)
}

private func check55(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check56($0) }
}

private func check57(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prepare"
}

private func check58(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

private func check62(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "no-change"
}

private func check63(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check61(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check62(v2) else { return false }
    guard let v3 = object["reason"], check63(v3) else { return false }
    return true
}

private func check65(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "blocked"
}

private func check66(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["unsupported","conflict","permission","invalid-input"].contains(text)
}

private func check67(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check64(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","code","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check65(v2) else { return false }
    guard let v3 = object["code"], check66(v3) else { return false }
    guard let v4 = object["reason"], check67(v4) else { return false }
    return true
}

private func check69(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "plan"
}

private func check72(_ value: Any) -> Bool {
    return check6(value)
}

private func check73(_ value: Any) -> Bool {
    return check6(value)
}

private func check74(_ value: Any) -> Bool {
    return check6(value)
}

private func check75(_ value: Any) -> Bool {
    return check11(value)
}

private func check76(_ value: Any) -> Bool {
    return check22(value)
}

private func check77(_ value: Any) -> Bool {
    return check6(value)
}

private func check78(_ value: Any) -> Bool {
    return check6(value)
}

private func check79(_ value: Any) -> Bool {
    return check11(value)
}

private func check82(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "absent"
}

private func check81(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check82(v2) else { return false }
    return true
}

private func check84(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "version"
}

private func check85(_ value: Any) -> Bool {
    return check11(value)
}

private func check83(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","version"] as [String])) else { return false }
    guard let v2 = object["kind"], check84(v2) else { return false }
    guard let v3 = object["version"], check85(v3) else { return false }
    return true
}

private func check80(_ value: Any) -> Bool {
    return [check81(value) ? 1 : 0, check83(value) ? 1 : 0].reduce(0, +) == 1
}

private func check86(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","approved-handles"].contains(text)
}

private func check88(_ value: Any) -> Bool {
    return check22(value)
}

private func check87(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check88($0) }
}

private func check90(_ value: Any) -> Bool {
    return check40(value)
}

private func check89(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check90($0) }
}

private func check91(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 4096
}

private func check93(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check92(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check93($0) }
}

private func check94(_ value: Any) -> Bool {
    return check22(value)
}

private func check71(_ value: Any) -> Bool {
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

private func check70(_ value: Any) -> Bool {
    return check71(value)
}

private func check68(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","plan"] as [String])) else { return false }
    guard let v2 = object["status"], check69(v2) else { return false }
    guard let v3 = object["plan"], check70(v3) else { return false }
    return true
}

private func check60(_ value: Any) -> Bool {
    return [check61(value) ? 1 : 0, check64(value) ? 1 : 0, check68(value) ? 1 : 0].reduce(0, +) == 1
}

private func check59(_ value: Any) -> Bool {
    return check60(value)
}

private func check44(_ value: Any) -> Bool {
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

private func check43(_ value: Any) -> Bool {
    return check44(value)
}

private func check97(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check98(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check99(_ value: Any) -> Bool {
    return check6(value)
}

private func check100(_ value: Any) -> Bool {
    return check6(value)
}

private func check101(_ value: Any) -> Bool {
    return check6(value)
}

private func check102(_ value: Any) -> Bool {
    return check6(value)
}

private func check103(_ value: Any) -> Bool {
    return check11(value)
}

private func check104(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

private func check105(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check106(_ value: Any) -> Bool {
    return check6(value)
}

private func check108(_ value: Any) -> Bool {
    return check6(value)
}

private func check107(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check108($0) }
}

private func check109(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "apply"
}

private func check110(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

private func check113(_ value: Any) -> Bool {
    return check71(value)
}

private func check114(_ value: Any) -> Bool {
    return check6(value)
}

private func check112(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["plan","reviewGrantID"] as [String])) else { return false }
    guard let v2 = object["plan"], check113(v2) else { return false }
    guard let v3 = object["reviewGrantID"], check114(v3) else { return false }
    return true
}

private func check111(_ value: Any) -> Bool {
    return check112(value)
}

private func check96(_ value: Any) -> Bool {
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

private func check95(_ value: Any) -> Bool {
    return check96(value)
}

private func check117(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check118(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check119(_ value: Any) -> Bool {
    return check6(value)
}

private func check120(_ value: Any) -> Bool {
    return check6(value)
}

private func check121(_ value: Any) -> Bool {
    return check6(value)
}

private func check122(_ value: Any) -> Bool {
    return check6(value)
}

private func check123(_ value: Any) -> Bool {
    return check11(value)
}

private func check124(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

private func check125(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check126(_ value: Any) -> Bool {
    return check6(value)
}

private func check128(_ value: Any) -> Bool {
    return check6(value)
}

private func check127(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check128($0) }
}

private func check129(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "apply"
}

private func check130(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

private func check134(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "confirmed"
}

private func check135(_ value: Any) -> Bool {
    return check6(value)
}

private func check136(_ value: Any) -> Bool {
    return check6(value)
}

private func check137(_ value: Any) -> Bool {
    return check11(value)
}

private func check140(_ value: Any) -> Bool {
    return check6(value)
}

private func check141(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 4096
}

private func check139(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["operationID","token"] as [String])) else { return false }
    guard let v2 = object["operationID"], check140(v2) else { return false }
    guard let v3 = object["token"], check141(v3) else { return false }
    return true
}

private func check138(_ value: Any) -> Bool {
    return check139(value)
}

private func check133(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","operationID","remoteID","writtenVersion","reconciliation"] as [String])) else { return false }
    guard let v2 = object["status"], check134(v2) else { return false }
    guard let v3 = object["operationID"], check135(v3) else { return false }
    guard let v4 = object["remoteID"], check136(v4) else { return false }
    guard let v5 = object["writtenVersion"], check137(v5) else { return false }
    guard let v6 = object["reconciliation"], check138(v6) else { return false }
    return true
}

private func check143(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "not-written"
}

private func check144(_ value: Any) -> Bool {
    return check6(value)
}

private func check145(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check142(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","operationID","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check143(v2) else { return false }
    guard let v3 = object["operationID"], check144(v3) else { return false }
    guard let v4 = object["reason"], check145(v4) else { return false }
    return true
}

private func check147(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "unknown"
}

private func check148(_ value: Any) -> Bool {
    return check6(value)
}

private func check149(_ value: Any) -> Bool {
    return check139(value)
}

private func check146(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","operationID","reconciliation"] as [String])) else { return false }
    guard let v2 = object["status"], check147(v2) else { return false }
    guard let v3 = object["operationID"], check148(v3) else { return false }
    guard let v4 = object["reconciliation"], check149(v4) else { return false }
    return true
}

private func check132(_ value: Any) -> Bool {
    return [check133(value) ? 1 : 0, check142(value) ? 1 : 0, check146(value) ? 1 : 0].reduce(0, +) == 1
}

private func check131(_ value: Any) -> Bool {
    return check132(value)
}

private func check116(_ value: Any) -> Bool {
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

private func check115(_ value: Any) -> Bool {
    return check116(value)
}

private func check152(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check153(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check154(_ value: Any) -> Bool {
    return check6(value)
}

private func check155(_ value: Any) -> Bool {
    return check6(value)
}

private func check156(_ value: Any) -> Bool {
    return check6(value)
}

private func check157(_ value: Any) -> Bool {
    return check6(value)
}

private func check158(_ value: Any) -> Bool {
    return check11(value)
}

private func check159(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

private func check160(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check161(_ value: Any) -> Bool {
    return check6(value)
}

private func check163(_ value: Any) -> Bool {
    return check6(value)
}

private func check162(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check163($0) }
}

private func check164(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "verify"
}

private func check165(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

private func check168(_ value: Any) -> Bool {
    return check71(value)
}

private func check169(_ value: Any) -> Bool {
    return check132(value)
}

private func check170(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["saved","failed","not-required"].contains(text)
}

private func check167(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["plan","receipt","localSave"] as [String])) else { return false }
    guard let v2 = object["plan"], check168(v2) else { return false }
    if let v = object["receipt"], !check169(v) { return false }
    guard let v4 = object["localSave"], check170(v4) else { return false }
    return true
}

private func check166(_ value: Any) -> Bool {
    return check167(value)
}

private func check151(_ value: Any) -> Bool {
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

private func check150(_ value: Any) -> Bool {
    return check151(value)
}

private func check173(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check174(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check175(_ value: Any) -> Bool {
    return check6(value)
}

private func check176(_ value: Any) -> Bool {
    return check6(value)
}

private func check177(_ value: Any) -> Bool {
    return check6(value)
}

private func check178(_ value: Any) -> Bool {
    return check6(value)
}

private func check179(_ value: Any) -> Bool {
    return check11(value)
}

private func check180(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create","publish","sync","import"].contains(text)
}

private func check181(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check182(_ value: Any) -> Bool {
    return check6(value)
}

private func check184(_ value: Any) -> Bool {
    return check6(value)
}

private func check183(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check184($0) }
}

private func check185(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "verify"
}

private func check186(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

private func check189(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["confirmed","not-written","unknown"].contains(text)
}

private func check190(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["matches-plan","changed","missing","unknown"].contains(text)
}

private func check191(_ value: Any) -> Bool {
    return check6(value)
}

private func check192(_ value: Any) -> Bool {
    return check11(value)
}

private func check193(_ value: Any) -> Bool {
    return check22(value)
}

private func check188(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["originalOperation","currentTarget","remoteID","observedVersion","remoteSnapshot"] as [String])) else { return false }
    guard let v2 = object["originalOperation"], check189(v2) else { return false }
    guard let v3 = object["currentTarget"], check190(v3) else { return false }
    if let v = object["remoteID"], !check191(v) { return false }
    if let v = object["observedVersion"], !check192(v) { return false }
    if let v = object["remoteSnapshot"], !check193(v) { return false }
    return true
}

private func check187(_ value: Any) -> Bool {
    return check188(value)
}

private func check172(_ value: Any) -> Bool {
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

private func check171(_ value: Any) -> Bool {
    return check172(value)
}

private func check0(_ value: Any) -> Bool {
    return [check1(value) ? 1 : 0, check43(value) ? 1 : 0, check95(value) ? 1 : 0, check115(value) ? 1 : 0, check150(value) ? 1 : 0, check171(value) ? 1 : 0].reduce(0, +) == 1
}

private func check196(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.readRange"
}

private func check197(_ value: Any) -> Bool {
    return check22(value)
}

private func check198(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check199(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 32768
}

private func check195(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","reference","offset","length"] as [String])) else { return false }
    guard let v2 = object["service"], check196(v2) else { return false }
    guard let v3 = object["reference"], check197(v3) else { return false }
    guard let v4 = object["offset"], check198(v4) else { return false }
    guard let v5 = object["length"], check199(v5) else { return false }
    return true
}

private func check201(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.begin"
}

private func check202(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

private func check203(_ value: Any) -> Bool {
    return check11(value)
}

private func check204(_ value: Any) -> Bool {
    return check22(value)
}

private func check200(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","length","revision","source"] as [String])) else { return false }
    guard let v2 = object["service"], check201(v2) else { return false }
    guard let v3 = object["length"], check202(v3) else { return false }
    guard let v4 = object["revision"], check203(v4) else { return false }
    if let v = object["source"], !check204(v) { return false }
    return true
}

private func check206(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.append"
}

private func check207(_ value: Any) -> Bool {
    return check6(value)
}

private func check208(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check210(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 0 && text.unicodeScalars.count <= 43692
}

private func check209(_ value: Any) -> Bool {
    return check210(value)
}

private func check205(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","uploadID","offset","bytes"] as [String])) else { return false }
    guard let v2 = object["service"], check206(v2) else { return false }
    guard let v3 = object["uploadID"], check207(v3) else { return false }
    guard let v4 = object["offset"], check208(v4) else { return false }
    guard let v5 = object["bytes"], check209(v5) else { return false }
    return true
}

private func check212(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.commit"
}

private func check213(_ value: Any) -> Bool {
    return check6(value)
}

private func check211(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","uploadID"] as [String])) else { return false }
    guard let v2 = object["service"], check212(v2) else { return false }
    guard let v3 = object["uploadID"], check213(v3) else { return false }
    return true
}

private func check215(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "http"
}

private func check216(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check217(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["GET","HEAD","POST","PUT","PATCH","DELETE"].contains(text)
}

private func check221(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 128
}

private func check222(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 0 && text.unicodeScalars.count <= 1024
}

private func check220(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["name","value"] as [String])) else { return false }
    guard let v2 = object["name"], check221(v2) else { return false }
    guard let v3 = object["value"], check222(v3) else { return false }
    return true
}

private func check219(_ value: Any) -> Bool {
    return check220(value)
}

private func check218(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 16 else { return false }
    return items.allSatisfy { check219($0) }
}

private func check223(_ value: Any) -> Bool {
    return check22(value)
}

private func check214(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","url","method","headers","body"] as [String])) else { return false }
    guard let v2 = object["service"], check215(v2) else { return false }
    guard let v3 = object["url"], check216(v3) else { return false }
    guard let v4 = object["method"], check217(v4) else { return false }
    guard let v5 = object["headers"], check218(v5) else { return false }
    if let v = object["body"], !check223(v) { return false }
    return true
}

private func check225(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "checkCancelled"
}

private func check224(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service"] as [String])) else { return false }
    guard let v2 = object["service"], check225(v2) else { return false }
    return true
}

private func check194(_ value: Any) -> Bool {
    return [check195(value) ? 1 : 0, check200(value) ? 1 : 0, check205(value) ? 1 : 0, check211(value) ? 1 : 0, check214(value) ? 1 : 0, check224(value) ? 1 : 0].reduce(0, +) == 1
}

private func check228(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check229(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.readRange"
}

private func check230(_ value: Any) -> Bool {
    return check210(value)
}

private func check231(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

private func check227(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","bytes","totalBytes"] as [String])) else { return false }
    guard let v2 = object["status"], check228(v2) else { return false }
    guard let v3 = object["service"], check229(v3) else { return false }
    guard let v4 = object["bytes"], check230(v4) else { return false }
    guard let v5 = object["totalBytes"], check231(v5) else { return false }
    return true
}

private func check233(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check234(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.begin"
}

private func check235(_ value: Any) -> Bool {
    return check6(value)
}

private func check232(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","uploadID"] as [String])) else { return false }
    guard let v2 = object["status"], check233(v2) else { return false }
    guard let v3 = object["service"], check234(v3) else { return false }
    guard let v4 = object["uploadID"], check235(v4) else { return false }
    return true
}

private func check237(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check238(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.append"
}

private func check236(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service"] as [String])) else { return false }
    guard let v2 = object["status"], check237(v2) else { return false }
    guard let v3 = object["service"], check238(v3) else { return false }
    return true
}

private func check240(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check241(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.commit"
}

private func check242(_ value: Any) -> Bool {
    return check22(value)
}

private func check239(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","reference"] as [String])) else { return false }
    guard let v2 = object["status"], check240(v2) else { return false }
    guard let v3 = object["service"], check241(v3) else { return false }
    guard let v4 = object["reference"], check242(v4) else { return false }
    return true
}

private func check244(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check245(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "http"
}

private func check246(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["response","rejected","cancelled","timedOut","failed"].contains(text)
}

private func check247(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["notStarted","possiblySent"].contains(text)
}

private func check248(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 100 && d <= 599
}

private func check252(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["content-type","etag","last-modified","retry-after","x-operation-id"].contains(text)
}

private func check253(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 0 && text.unicodeScalars.count <= 1024
}

private func check251(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["name","value"] as [String])) else { return false }
    guard let v2 = object["name"], check252(v2) else { return false }
    guard let v3 = object["value"], check253(v3) else { return false }
    return true
}

private func check250(_ value: Any) -> Bool {
    return check251(value)
}

private func check249(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 16 else { return false }
    return items.allSatisfy { check250($0) }
}

private func check254(_ value: Any) -> Bool {
    return check22(value)
}

private func check243(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","result","sendState","httpStatus","headers","body"] as [String])) else { return false }
    guard let v2 = object["status"], check244(v2) else { return false }
    guard let v3 = object["service"], check245(v3) else { return false }
    guard let v4 = object["result"], check246(v4) else { return false }
    guard let v5 = object["sendState"], check247(v5) else { return false }
    if let v = object["httpStatus"], !check248(v) { return false }
    guard let v7 = object["headers"], check249(v7) else { return false }
    if let v = object["body"], !check254(v) { return false }
    return true
}

private func check256(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check257(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "checkCancelled"
}

private func check255(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service"] as [String])) else { return false }
    guard let v2 = object["status"], check256(v2) else { return false }
    guard let v3 = object["service"], check257(v3) else { return false }
    return true
}

private func check259(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "error"
}

private func check260(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["invalid-input","unauthorized","cancelled","expired","budget","unavailable"].contains(text)
}

private func check258(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","code"] as [String])) else { return false }
    guard let v2 = object["status"], check259(v2) else { return false }
    guard let v3 = object["code"], check260(v3) else { return false }
    return true
}

private func check226(_ value: Any) -> Bool {
    return [check227(value) ? 1 : 0, check232(value) ? 1 : 0, check236(value) ? 1 : 0, check239(value) ? 1 : 0, check243(value) ? 1 : 0, check255(value) ? 1 : 0, check258(value) ? 1 : 0].reduce(0, +) == 1
}

private func check264(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check265(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check266(_ value: Any) -> Bool {
    return check6(value)
}

private func check267(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check268(_ value: Any) -> Bool {
    return check6(value)
}

private func check269(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check270(_ value: Any) -> Bool {
    return check6(value)
}

private func check271(_ value: Any) -> Bool {
    return check11(value)
}

private func check272(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "configuration.validate"
}

private func check279(_ value: Any) -> Bool {
    return check6(value)
}

private func check280(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check278(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","value"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check279(v2) else { return false }
    guard let v3 = object["value"], check280(v3) else { return false }
    return true
}

private func check282(_ value: Any) -> Bool {
    return check6(value)
}

private func check283(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check281(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","value"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check282(v2) else { return false }
    guard let v3 = object["value"], check283(v3) else { return false }
    return true
}

private func check277(_ value: Any) -> Bool {
    return [check278(value) ? 1 : 0, check281(value) ? 1 : 0].reduce(0, +) == 1
}

private func check276(_ value: Any) -> Bool {
    return check277(value)
}

private func check275(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check276($0) }
}

private func check284(_ value: Any) -> Bool {
    return check6(value)
}

private func check274(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["values","accountID"] as [String])) else { return false }
    guard let v2 = object["values"], check275(v2) else { return false }
    if let v = object["accountID"], !check284(v) { return false }
    return true
}

private func check273(_ value: Any) -> Bool {
    return check274(value)
}

private func check285(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check286(_ value: Any) -> Bool {
    return check6(value)
}

private func check288(_ value: Any) -> Bool {
    return check6(value)
}

private func check287(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check288($0) }
}

private func check263(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check264(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check265(v3) else { return false }
    guard let v4 = object["requestID"], check266(v4) else { return false }
    guard let v5 = object["generation"], check267(v5) else { return false }
    guard let v6 = object["installationID"], check268(v6) else { return false }
    guard let v7 = object["installationGeneration"], check269(v7) else { return false }
    guard let v8 = object["integrationID"], check270(v8) else { return false }
    guard let v9 = object["packageVersion"], check271(v9) else { return false }
    guard let v10 = object["provider"], check272(v10) else { return false }
    guard let v11 = object["payload"], check273(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check285(v12) else { return false }
    guard let v13 = object["cancellationID"], check286(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check287(v14) else { return false }
    return true
}

private func check262(_ value: Any) -> Bool {
    return check263(value)
}

private func check291(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check292(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check293(_ value: Any) -> Bool {
    return check6(value)
}

private func check294(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check295(_ value: Any) -> Bool {
    return check6(value)
}

private func check296(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check297(_ value: Any) -> Bool {
    return check6(value)
}

private func check298(_ value: Any) -> Bool {
    return check11(value)
}

private func check299(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "account.resolve"
}

private func check302(_ value: Any) -> Bool {
    return check6(value)
}

private func check303(_ value: Any) -> Bool {
    return check6(value)
}

private func check301(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["accountID","methodID"] as [String])) else { return false }
    guard let v2 = object["accountID"], check302(v2) else { return false }
    guard let v3 = object["methodID"], check303(v3) else { return false }
    return true
}

private func check300(_ value: Any) -> Bool {
    return check301(value)
}

private func check304(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check305(_ value: Any) -> Bool {
    return check6(value)
}

private func check307(_ value: Any) -> Bool {
    return check6(value)
}

private func check306(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check307($0) }
}

private func check290(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check291(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check292(v3) else { return false }
    guard let v4 = object["requestID"], check293(v4) else { return false }
    guard let v5 = object["generation"], check294(v5) else { return false }
    guard let v6 = object["installationID"], check295(v6) else { return false }
    guard let v7 = object["installationGeneration"], check296(v7) else { return false }
    guard let v8 = object["integrationID"], check297(v8) else { return false }
    guard let v9 = object["packageVersion"], check298(v9) else { return false }
    guard let v10 = object["provider"], check299(v10) else { return false }
    guard let v11 = object["payload"], check300(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check304(v12) else { return false }
    guard let v13 = object["cancellationID"], check305(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check306(v14) else { return false }
    return true
}

private func check289(_ value: Any) -> Bool {
    return check290(value)
}

private func check310(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check311(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check312(_ value: Any) -> Bool {
    return check6(value)
}

private func check313(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check314(_ value: Any) -> Bool {
    return check6(value)
}

private func check315(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check316(_ value: Any) -> Bool {
    return check6(value)
}

private func check317(_ value: Any) -> Bool {
    return check11(value)
}

private func check318(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "locations.query"
}

private func check321(_ value: Any) -> Bool {
    return check6(value)
}

private func check323(_ value: Any) -> Bool {
    return check277(value)
}

private func check322(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check323($0) }
}

private func check324(_ value: Any) -> Bool {
    return check6(value)
}

private func check325(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check326(_ value: Any) -> Bool {
    return check6(value)
}

private func check327(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check320(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","values","accountID","search","parentID","cursor"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check321(v2) else { return false }
    guard let v3 = object["values"], check322(v3) else { return false }
    if let v = object["accountID"], !check324(v) { return false }
    if let v = object["search"], !check325(v) { return false }
    if let v = object["parentID"], !check326(v) { return false }
    if let v = object["cursor"], !check327(v) { return false }
    return true
}

private func check319(_ value: Any) -> Bool {
    return check320(value)
}

private func check328(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check329(_ value: Any) -> Bool {
    return check6(value)
}

private func check331(_ value: Any) -> Bool {
    return check6(value)
}

private func check330(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check331($0) }
}

private func check309(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check310(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check311(v3) else { return false }
    guard let v4 = object["requestID"], check312(v4) else { return false }
    guard let v5 = object["generation"], check313(v5) else { return false }
    guard let v6 = object["installationID"], check314(v6) else { return false }
    guard let v7 = object["installationGeneration"], check315(v7) else { return false }
    guard let v8 = object["integrationID"], check316(v8) else { return false }
    guard let v9 = object["packageVersion"], check317(v9) else { return false }
    guard let v10 = object["provider"], check318(v10) else { return false }
    guard let v11 = object["payload"], check319(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check328(v12) else { return false }
    guard let v13 = object["cancellationID"], check329(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check330(v14) else { return false }
    return true
}

private func check308(_ value: Any) -> Bool {
    return check309(value)
}

private func check334(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check335(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check336(_ value: Any) -> Bool {
    return check6(value)
}

private func check337(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check338(_ value: Any) -> Bool {
    return check6(value)
}

private func check339(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check340(_ value: Any) -> Bool {
    return check6(value)
}

private func check341(_ value: Any) -> Bool {
    return check11(value)
}

private func check342(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "remote.read"
}

private func check345(_ value: Any) -> Bool {
    return check6(value)
}

private func check347(_ value: Any) -> Bool {
    return check277(value)
}

private func check346(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check347($0) }
}

private func check348(_ value: Any) -> Bool {
    return check6(value)
}

private func check349(_ value: Any) -> Bool {
    return check11(value)
}

private func check344(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["targetID","values","accountID","expectedRevision"] as [String])) else { return false }
    guard let v2 = object["targetID"], check345(v2) else { return false }
    guard let v3 = object["values"], check346(v3) else { return false }
    if let v = object["accountID"], !check348(v) { return false }
    if let v = object["expectedRevision"], !check349(v) { return false }
    return true
}

private func check343(_ value: Any) -> Bool {
    return check344(value)
}

private func check350(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check351(_ value: Any) -> Bool {
    return check6(value)
}

private func check353(_ value: Any) -> Bool {
    return check6(value)
}

private func check352(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check353($0) }
}

private func check333(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check334(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check335(v3) else { return false }
    guard let v4 = object["requestID"], check336(v4) else { return false }
    guard let v5 = object["generation"], check337(v5) else { return false }
    guard let v6 = object["installationID"], check338(v6) else { return false }
    guard let v7 = object["installationGeneration"], check339(v7) else { return false }
    guard let v8 = object["integrationID"], check340(v8) else { return false }
    guard let v9 = object["packageVersion"], check341(v9) else { return false }
    guard let v10 = object["provider"], check342(v10) else { return false }
    guard let v11 = object["payload"], check343(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check350(v12) else { return false }
    guard let v13 = object["cancellationID"], check351(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check352(v14) else { return false }
    return true
}

private func check332(_ value: Any) -> Bool {
    return check333(value)
}

private func check261(_ value: Any) -> Bool {
    return [check262(value) ? 1 : 0, check289(value) ? 1 : 0, check308(value) ? 1 : 0, check332(value) ? 1 : 0].reduce(0, +) == 1
}

private func check357(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check358(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check359(_ value: Any) -> Bool {
    return check6(value)
}

private func check360(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check361(_ value: Any) -> Bool {
    return check6(value)
}

private func check362(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check363(_ value: Any) -> Bool {
    return check6(value)
}

private func check364(_ value: Any) -> Bool {
    return check11(value)
}

private func check365(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "configuration.validate"
}

private func check371(_ value: Any) -> Bool {
    return check6(value)
}

private func check372(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["required","invalid","unavailable","permission-denied"].contains(text)
}

private func check373(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check370(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","code","message"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check371(v2) else { return false }
    guard let v3 = object["code"], check372(v3) else { return false }
    guard let v4 = object["message"], check373(v4) else { return false }
    return true
}

private func check369(_ value: Any) -> Bool {
    return check370(value)
}

private func check368(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check369($0) }
}

private func check367(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["errors"] as [String])) else { return false }
    guard let v2 = object["errors"], check368(v2) else { return false }
    return true
}

private func check366(_ value: Any) -> Bool {
    return check367(value)
}

private func check356(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check357(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check358(v3) else { return false }
    guard let v4 = object["requestID"], check359(v4) else { return false }
    guard let v5 = object["generation"], check360(v5) else { return false }
    guard let v6 = object["installationID"], check361(v6) else { return false }
    guard let v7 = object["installationGeneration"], check362(v7) else { return false }
    guard let v8 = object["integrationID"], check363(v8) else { return false }
    guard let v9 = object["packageVersion"], check364(v9) else { return false }
    guard let v10 = object["provider"], check365(v10) else { return false }
    guard let v11 = object["payload"], check366(v11) else { return false }
    return true
}

private func check355(_ value: Any) -> Bool {
    return check356(value)
}

private func check376(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check377(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check378(_ value: Any) -> Bool {
    return check6(value)
}

private func check379(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check380(_ value: Any) -> Bool {
    return check6(value)
}

private func check381(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check382(_ value: Any) -> Bool {
    return check6(value)
}

private func check383(_ value: Any) -> Bool {
    return check11(value)
}

private func check384(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "account.resolve"
}

private func check389(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "connected"
}

private func check390(_ value: Any) -> Bool {
    return check6(value)
}

private func check391(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check388(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","subjectID","displayName"] as [String])) else { return false }
    guard let v2 = object["status"], check389(v2) else { return false }
    guard let v3 = object["subjectID"], check390(v3) else { return false }
    guard let v4 = object["displayName"], check391(v4) else { return false }
    return true
}

private func check387(_ value: Any) -> Bool {
    return check388(value)
}

private func check394(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "unavailable"
}

private func check395(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["not-found","permission-denied","authentication-required","unsupported","changed"].contains(text)
}

private func check393(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check394(v2) else { return false }
    guard let v3 = object["reason"], check395(v3) else { return false }
    return true
}

private func check392(_ value: Any) -> Bool {
    return check393(value)
}

private func check386(_ value: Any) -> Bool {
    return [check387(value) ? 1 : 0, check392(value) ? 1 : 0].reduce(0, +) == 1
}

private func check385(_ value: Any) -> Bool {
    return check386(value)
}

private func check375(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check376(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check377(v3) else { return false }
    guard let v4 = object["requestID"], check378(v4) else { return false }
    guard let v5 = object["generation"], check379(v5) else { return false }
    guard let v6 = object["installationID"], check380(v6) else { return false }
    guard let v7 = object["installationGeneration"], check381(v7) else { return false }
    guard let v8 = object["integrationID"], check382(v8) else { return false }
    guard let v9 = object["packageVersion"], check383(v9) else { return false }
    guard let v10 = object["provider"], check384(v10) else { return false }
    guard let v11 = object["payload"], check385(v11) else { return false }
    return true
}

private func check374(_ value: Any) -> Bool {
    return check375(value)
}

private func check398(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check399(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check400(_ value: Any) -> Bool {
    return check6(value)
}

private func check401(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check402(_ value: Any) -> Bool {
    return check6(value)
}

private func check403(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check404(_ value: Any) -> Bool {
    return check6(value)
}

private func check405(_ value: Any) -> Bool {
    return check11(value)
}

private func check406(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "locations.query"
}

private func check412(_ value: Any) -> Bool {
    return check6(value)
}

private func check413(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check414(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check415(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check416(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check417(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check411(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","name","description","expandable","selectable","unavailableReason"] as [String])) else { return false }
    guard let v2 = object["id"], check412(v2) else { return false }
    guard let v3 = object["name"], check413(v3) else { return false }
    if let v = object["description"], !check414(v) { return false }
    guard let v5 = object["expandable"], check415(v5) else { return false }
    guard let v6 = object["selectable"], check416(v6) else { return false }
    if let v = object["unavailableReason"], !check417(v) { return false }
    return true
}

private func check410(_ value: Any) -> Bool {
    return check411(value)
}

private func check409(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 100 else { return false }
    return items.allSatisfy { check410($0) }
}

private func check418(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check408(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["items","nextCursor"] as [String])) else { return false }
    guard let v2 = object["items"], check409(v2) else { return false }
    if let v = object["nextCursor"], !check418(v) { return false }
    return true
}

private func check407(_ value: Any) -> Bool {
    return check408(value)
}

private func check397(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check398(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check399(v3) else { return false }
    guard let v4 = object["requestID"], check400(v4) else { return false }
    guard let v5 = object["generation"], check401(v5) else { return false }
    guard let v6 = object["installationID"], check402(v6) else { return false }
    guard let v7 = object["installationGeneration"], check403(v7) else { return false }
    guard let v8 = object["integrationID"], check404(v8) else { return false }
    guard let v9 = object["packageVersion"], check405(v9) else { return false }
    guard let v10 = object["provider"], check406(v10) else { return false }
    guard let v11 = object["payload"], check407(v11) else { return false }
    return true
}

private func check396(_ value: Any) -> Bool {
    return check397(value)
}

private func check421(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check422(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check423(_ value: Any) -> Bool {
    return check6(value)
}

private func check424(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check425(_ value: Any) -> Bool {
    return check6(value)
}

private func check426(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check427(_ value: Any) -> Bool {
    return check6(value)
}

private func check428(_ value: Any) -> Bool {
    return check11(value)
}

private func check429(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "remote.read"
}

private func check434(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "snapshot"
}

private func check435(_ value: Any) -> Bool {
    return check6(value)
}

private func check436(_ value: Any) -> Bool {
    return check11(value)
}

private func check437(_ value: Any) -> Bool {
    return check22(value)
}

private func check433(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","remoteID","revision","content"] as [String])) else { return false }
    guard let v2 = object["status"], check434(v2) else { return false }
    guard let v3 = object["remoteID"], check435(v3) else { return false }
    guard let v4 = object["revision"], check436(v4) else { return false }
    guard let v5 = object["content"], check437(v5) else { return false }
    return true
}

private func check432(_ value: Any) -> Bool {
    return check433(value)
}

private func check438(_ value: Any) -> Bool {
    return check393(value)
}

private func check431(_ value: Any) -> Bool {
    return [check432(value) ? 1 : 0, check438(value) ? 1 : 0].reduce(0, +) == 1
}

private func check430(_ value: Any) -> Bool {
    return check431(value)
}

private func check420(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check421(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check422(v3) else { return false }
    guard let v4 = object["requestID"], check423(v4) else { return false }
    guard let v5 = object["generation"], check424(v5) else { return false }
    guard let v6 = object["installationID"], check425(v6) else { return false }
    guard let v7 = object["installationGeneration"], check426(v7) else { return false }
    guard let v8 = object["integrationID"], check427(v8) else { return false }
    guard let v9 = object["packageVersion"], check428(v9) else { return false }
    guard let v10 = object["provider"], check429(v10) else { return false }
    guard let v11 = object["payload"], check430(v11) else { return false }
    return true
}

private func check419(_ value: Any) -> Bool {
    return check420(value)
}

private func check354(_ value: Any) -> Bool {
    return [check355(value) ? 1 : 0, check374(value) ? 1 : 0, check396(value) ? 1 : 0, check419(value) ? 1 : 0].reduce(0, +) == 1
}

private func check440(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","host-account"].contains(text)
}

private func check442(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check441(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check442($0) }
}

private func check450(_ value: Any) -> Bool {
    return check6(value)
}

private func check451(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check452(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check453(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check455(_ value: Any) -> Bool {
    return check6(value)
}

private func check454(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check455($0) }
}

private func check456(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "text"
}

private func check457(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check449(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default"] as [String])) else { return false }
    guard let v2 = object["id"], check450(v2) else { return false }
    guard let v3 = object["role"], check451(v3) else { return false }
    guard let v4 = object["label"], check452(v4) else { return false }
    guard let v5 = object["required"], check453(v5) else { return false }
    if let v = object["dependsOn"], !check454(v) { return false }
    guard let v7 = object["kind"], check456(v7) else { return false }
    if let v = object["default"], !check457(v) { return false }
    return true
}

private func check448(_ value: Any) -> Bool {
    return check449(value)
}

private func check460(_ value: Any) -> Bool {
    return check6(value)
}

private func check461(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check462(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check463(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check465(_ value: Any) -> Bool {
    return check6(value)
}

private func check464(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check465($0) }
}

private func check466(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "url"
}

private func check467(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check459(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default"] as [String])) else { return false }
    guard let v2 = object["id"], check460(v2) else { return false }
    guard let v3 = object["role"], check461(v3) else { return false }
    guard let v4 = object["label"], check462(v4) else { return false }
    guard let v5 = object["required"], check463(v5) else { return false }
    if let v = object["dependsOn"], !check464(v) { return false }
    guard let v7 = object["kind"], check466(v7) else { return false }
    if let v = object["default"], !check467(v) { return false }
    return true
}

private func check458(_ value: Any) -> Bool {
    return check459(value)
}

private func check470(_ value: Any) -> Bool {
    return check6(value)
}

private func check471(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check472(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check473(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check475(_ value: Any) -> Bool {
    return check6(value)
}

private func check474(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check475($0) }
}

private func check476(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "choice"
}

private func check477(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check481(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check482(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check480(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["value","label"] as [String])) else { return false }
    guard let v2 = object["value"], check481(v2) else { return false }
    guard let v3 = object["label"], check482(v3) else { return false }
    return true
}

private func check479(_ value: Any) -> Bool {
    return check480(value)
}

private func check478(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 64 else { return false }
    return items.allSatisfy { check479($0) }
}

private func check469(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default","options"] as [String])) else { return false }
    guard let v2 = object["id"], check470(v2) else { return false }
    guard let v3 = object["role"], check471(v3) else { return false }
    guard let v4 = object["label"], check472(v4) else { return false }
    guard let v5 = object["required"], check473(v5) else { return false }
    if let v = object["dependsOn"], !check474(v) { return false }
    guard let v7 = object["kind"], check476(v7) else { return false }
    if let v = object["default"], !check477(v) { return false }
    guard let v9 = object["options"], check478(v9) else { return false }
    return true
}

private func check468(_ value: Any) -> Bool {
    return check469(value)
}

private func check485(_ value: Any) -> Bool {
    return check6(value)
}

private func check486(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check487(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check488(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check490(_ value: Any) -> Bool {
    return check6(value)
}

private func check489(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check490($0) }
}

private func check491(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "boolean"
}

private func check492(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check484(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default"] as [String])) else { return false }
    guard let v2 = object["id"], check485(v2) else { return false }
    guard let v3 = object["role"], check486(v3) else { return false }
    guard let v4 = object["label"], check487(v4) else { return false }
    guard let v5 = object["required"], check488(v5) else { return false }
    if let v = object["dependsOn"], !check489(v) { return false }
    guard let v7 = object["kind"], check491(v7) else { return false }
    if let v = object["default"], !check492(v) { return false }
    return true
}

private func check483(_ value: Any) -> Bool {
    return check484(value)
}

private func check495(_ value: Any) -> Bool {
    return check6(value)
}

private func check496(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check497(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check498(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check500(_ value: Any) -> Bool {
    return check6(value)
}

private func check499(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check500($0) }
}

private func check501(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "location"
}

private func check494(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind"] as [String])) else { return false }
    guard let v2 = object["id"], check495(v2) else { return false }
    guard let v3 = object["role"], check496(v3) else { return false }
    guard let v4 = object["label"], check497(v4) else { return false }
    guard let v5 = object["required"], check498(v5) else { return false }
    if let v = object["dependsOn"], !check499(v) { return false }
    guard let v7 = object["kind"], check501(v7) else { return false }
    return true
}

private func check493(_ value: Any) -> Bool {
    return check494(value)
}

private func check447(_ value: Any) -> Bool {
    return [check448(value) ? 1 : 0, check458(value) ? 1 : 0, check468(value) ? 1 : 0, check483(value) ? 1 : 0, check493(value) ? 1 : 0].reduce(0, +) == 1
}

private func check446(_ value: Any) -> Bool {
    return check447(value)
}

private func check445(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check446($0) }
}

private func check444(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fields"] as [String])) else { return false }
    guard let v2 = object["fields"], check445(v2) else { return false }
    return true
}

private func check443(_ value: Any) -> Bool {
    return check444(value)
}

private func check508(_ value: Any) -> Bool {
    return check6(value)
}

private func check509(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "bearer-token"
}

private func check510(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check507(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","kind","label"] as [String])) else { return false }
    guard let v2 = object["id"], check508(v2) else { return false }
    guard let v3 = object["kind"], check509(v3) else { return false }
    guard let v4 = object["label"], check510(v4) else { return false }
    return true
}

private func check506(_ value: Any) -> Bool {
    return check507(value)
}

private func check513(_ value: Any) -> Bool {
    return check6(value)
}

private func check514(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "oauth2"
}

private func check515(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check516(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check517(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check518(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check520(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check519(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check520($0) }
}

private func check521(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["form","json"].contains(text)
}

private func check522(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","body","basic"].contains(text)
}

private func check523(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "S256"
}

private func check524(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["public-client","user-application"].contains(text)
}

private func check525(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check512(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","kind","label","authorizationEndpoint","tokenEndpoint","refreshEndpoint","scopes","tokenRequestEncoding","clientAuthentication","pkce","clientConfiguration","clientID"] as [String])) else { return false }
    guard let v2 = object["id"], check513(v2) else { return false }
    guard let v3 = object["kind"], check514(v3) else { return false }
    guard let v4 = object["label"], check515(v4) else { return false }
    guard let v5 = object["authorizationEndpoint"], check516(v5) else { return false }
    guard let v6 = object["tokenEndpoint"], check517(v6) else { return false }
    if let v = object["refreshEndpoint"], !check518(v) { return false }
    guard let v8 = object["scopes"], check519(v8) else { return false }
    guard let v9 = object["tokenRequestEncoding"], check521(v9) else { return false }
    guard let v10 = object["clientAuthentication"], check522(v10) else { return false }
    guard let v11 = object["pkce"], check523(v11) else { return false }
    guard let v12 = object["clientConfiguration"], check524(v12) else { return false }
    if let v = object["clientID"], !check525(v) { return false }
    return true
}

private func check511(_ value: Any) -> Bool {
    return check512(value)
}

private func check505(_ value: Any) -> Bool {
    return [check506(value) ? 1 : 0, check511(value) ? 1 : 0].reduce(0, +) == 1
}

private func check504(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 8 else { return false }
    return items.allSatisfy { check505($0) }
}

private func check503(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["methods"] as [String])) else { return false }
    guard let v2 = object["methods"], check504(v2) else { return false }
    return true
}

private func check502(_ value: Any) -> Bool {
    return check503(value)
}

private func check439(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["authentication","networkOrigins","configuration","account"] as [String])) else { return false }
    guard let v2 = object["authentication"], check440(v2) else { return false }
    guard let v3 = object["networkOrigins"], check441(v3) else { return false }
    if let v = object["configuration"], !check443(v) { return false }
    if let v = object["account"], !check502(v) { return false }
    return true
}
