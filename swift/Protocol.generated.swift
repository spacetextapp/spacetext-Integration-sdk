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
        guard let object = try wireJSONObject(data) as? [String: Any], check439(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedHostServiceResponse {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check472(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedProviderRequest {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check508(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedProviderResponse {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check601(object) else { throw ProtocolValidationError.invalidEnvelope }
        if let chunk = object["bytes"] as? String {
            guard let bytes = Data(base64Encoded: chunk), bytes.count <= 32768, bytes.base64EncodedString() == chunk else { throw ProtocolValidationError.invalidEnvelope }
        }
        self.json = object
    }
}

public struct ValidatedProviderDeclarations {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard let object = try wireJSONObject(data) as? [String: Any], check686(object), validProviderDeclarationSemantics(object) else { throw ProtocolValidationError.invalidEnvelope }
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

private func check198(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check199(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check200(_ value: Any) -> Bool {
    return check6(value)
}

private func check201(_ value: Any) -> Bool {
    return check6(value)
}

private func check202(_ value: Any) -> Bool {
    return check6(value)
}

private func check203(_ value: Any) -> Bool {
    return check6(value)
}

private func check204(_ value: Any) -> Bool {
    return check11(value)
}

private func check205(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "sync"
}

private func check206(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check207(_ value: Any) -> Bool {
    return check6(value)
}

private func check209(_ value: Any) -> Bool {
    return check6(value)
}

private func check208(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check209($0) }
}

private func check197(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","callID","runID","operationID","integrationID","packageVersion","module","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check198(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check199(v3) else { return false }
    guard let v4 = object["callID"], check200(v4) else { return false }
    guard let v5 = object["runID"], check201(v5) else { return false }
    guard let v6 = object["operationID"], check202(v6) else { return false }
    guard let v7 = object["integrationID"], check203(v7) else { return false }
    guard let v8 = object["packageVersion"], check204(v8) else { return false }
    guard let v9 = object["module"], check205(v9) else { return false }
    guard let v10 = object["deadlineEpochMilliseconds"], check206(v10) else { return false }
    guard let v11 = object["cancellationID"], check207(v11) else { return false }
    guard let v12 = object["capabilityReferences"], check208(v12) else { return false }
    return true
}

private func check196(_ value: Any) -> Bool {
    return check197(value)
}

private func check211(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prepare"
}

private func check212(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

private func check216(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "analyze"
}

private func check217(_ value: Any) -> Bool {
    return check6(value)
}

private func check218(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

private func check220(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 64 && text.unicodeScalars.count <= 64
}

private func check219(_ value: Any) -> Bool {
    return check220(value)
}

private func check225(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "file"
}

private func check226(_ value: Any) -> Bool {
    return check22(value)
}

private func check227(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

private func check230(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "binary"
}

private func check229(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check230(v2) else { return false }
    return true
}

private func check232(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "text"
}

private func check233(_ value: Any) -> Bool {
    return check11(value)
}

private func check235(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 255
}

private func check234(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 8 else { return false }
    return items.allSatisfy { check235($0) }
}

private func check236(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["lf","crlf","cr","mixed"].contains(text)
}

private func check231(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","encoding","bom","newline"] as [String])) else { return false }
    guard let v2 = object["kind"], check232(v2) else { return false }
    guard let v3 = object["encoding"], check233(v3) else { return false }
    guard let v4 = object["bom"], check234(v4) else { return false }
    guard let v5 = object["newline"], check236(v5) else { return false }
    return true
}

private func check228(_ value: Any) -> Bool {
    return [check229(value) ? 1 : 0, check231(value) ? 1 : 0].reduce(0, +) == 1
}

private func check224(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","content","byteLength","format"] as [String])) else { return false }
    guard let v2 = object["kind"], check225(v2) else { return false }
    guard let v3 = object["content"], check226(v3) else { return false }
    guard let v4 = object["byteLength"], check227(v4) else { return false }
    guard let v5 = object["format"], check228(v5) else { return false }
    return true
}

private func check238(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "structured"
}

private func check239(_ value: Any) -> Bool {
    return check22(value)
}

private func check240(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

private func check241(_ value: Any) -> Bool {
    return check11(value)
}

private func check242(_ value: Any) -> Bool {
    return check11(value)
}

private func check237(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","content","byteLength","revision","mappingVersion"] as [String])) else { return false }
    guard let v2 = object["kind"], check238(v2) else { return false }
    guard let v3 = object["content"], check239(v3) else { return false }
    guard let v4 = object["byteLength"], check240(v4) else { return false }
    guard let v5 = object["revision"], check241(v5) else { return false }
    guard let v6 = object["mappingVersion"], check242(v6) else { return false }
    return true
}

private func check223(_ value: Any) -> Bool {
    return [check224(value) ? 1 : 0, check237(value) ? 1 : 0].reduce(0, +) == 1
}

private func check222(_ value: Any) -> Bool {
    return check223(value)
}

private func check243(_ value: Any) -> Bool {
    return check223(value)
}

private func check244(_ value: Any) -> Bool {
    return check223(value)
}

private func check245(_ value: Any) -> Bool {
    return check223(value)
}

private func check221(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["local","remote","baseLocal","baseRemote"] as [String])) else { return false }
    guard let v2 = object["local"], check222(v2) else { return false }
    guard let v3 = object["remote"], check243(v3) else { return false }
    if let v = object["baseLocal"], !check244(v) { return false }
    if let v = object["baseRemote"], !check245(v) { return false }
    return true
}

private func check246(_ value: Any) -> Bool {
    return check11(value)
}

private func check215(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","analysisID","analysisGeneration","inputDigest","input","mappingVersion"] as [String])) else { return false }
    guard let v2 = object["kind"], check216(v2) else { return false }
    guard let v3 = object["analysisID"], check217(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check218(v4) else { return false }
    guard let v5 = object["inputDigest"], check219(v5) else { return false }
    guard let v6 = object["input"], check221(v6) else { return false }
    guard let v7 = object["mappingVersion"], check246(v7) else { return false }
    return true
}

private func check248(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "materialize"
}

private func check249(_ value: Any) -> Bool {
    return check6(value)
}

private func check250(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

private func check251(_ value: Any) -> Bool {
    return check220(value)
}

private func check252(_ value: Any) -> Bool {
    return check220(value)
}

private func check255(_ value: Any) -> Bool {
    return check6(value)
}

private func check256(_ value: Any) -> Bool {
    return check6(value)
}

private func check257(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

private func check258(_ value: Any) -> Bool {
    return check220(value)
}

private func check259(_ value: Any) -> Bool {
    return check220(value)
}

private func check260(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["local","remote","merged","copy"].contains(text)
}

private func check261(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","local","remote","both"].contains(text)
}

private func check262(_ value: Any) -> Bool {
    return check22(value)
}

private func check254(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["resolutionID","analysisID","analysisGeneration","inputDigest","comparisonDigest","kind","effect","content"] as [String])) else { return false }
    guard let v2 = object["resolutionID"], check255(v2) else { return false }
    guard let v3 = object["analysisID"], check256(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check257(v4) else { return false }
    guard let v5 = object["inputDigest"], check258(v5) else { return false }
    guard let v6 = object["comparisonDigest"], check259(v6) else { return false }
    guard let v7 = object["kind"], check260(v7) else { return false }
    guard let v8 = object["effect"], check261(v8) else { return false }
    guard let v9 = object["content"], check262(v9) else { return false }
    return true
}

private func check253(_ value: Any) -> Bool {
    return check254(value)
}

private func check264(_ value: Any) -> Bool {
    return check6(value)
}

private func check265(_ value: Any) -> Bool {
    return check6(value)
}

private func check266(_ value: Any) -> Bool {
    return check11(value)
}

private func check267(_ value: Any) -> Bool {
    return check6(value)
}

private func check268(_ value: Any) -> Bool {
    return check11(value)
}

private func check272(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "absent"
}

private func check271(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check272(v2) else { return false }
    return true
}

private func check274(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "version"
}

private func check277(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "fixed"
}

private func check278(_ value: Any) -> Bool {
    return check11(value)
}

private func check276(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","value"] as [String])) else { return false }
    guard let v2 = object["kind"], check277(v2) else { return false }
    guard let v3 = object["value"], check278(v3) else { return false }
    return true
}

private func check280(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prior-result"
}

private func check281(_ value: Any) -> Bool {
    return check6(value)
}

private func check282(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "writtenVersion"
}

private func check279(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","childID","field"] as [String])) else { return false }
    guard let v2 = object["kind"], check280(v2) else { return false }
    guard let v3 = object["childID"], check281(v3) else { return false }
    guard let v4 = object["field"], check282(v4) else { return false }
    return true
}

private func check275(_ value: Any) -> Bool {
    return [check276(value) ? 1 : 0, check279(value) ? 1 : 0].reduce(0, +) == 1
}

private func check273(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","version"] as [String])) else { return false }
    guard let v2 = object["kind"], check274(v2) else { return false }
    guard let v3 = object["version"], check275(v3) else { return false }
    return true
}

private func check270(_ value: Any) -> Bool {
    return [check271(value) ? 1 : 0, check273(value) ? 1 : 0].reduce(0, +) == 1
}

private func check269(_ value: Any) -> Bool {
    return check270(value)
}

private func check263(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["operationID","integrationID","packageVersion","targetID","mappingVersion","remotePrecondition"] as [String])) else { return false }
    guard let v2 = object["operationID"], check264(v2) else { return false }
    guard let v3 = object["integrationID"], check265(v3) else { return false }
    guard let v4 = object["packageVersion"], check266(v4) else { return false }
    guard let v5 = object["targetID"], check267(v5) else { return false }
    guard let v6 = object["mappingVersion"], check268(v6) else { return false }
    guard let v7 = object["remotePrecondition"], check269(v7) else { return false }
    return true
}

private func check247(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","analysisID","analysisGeneration","inputDigest","comparisonDigest","resolution","planContext"] as [String])) else { return false }
    guard let v2 = object["kind"], check248(v2) else { return false }
    guard let v3 = object["analysisID"], check249(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check250(v4) else { return false }
    guard let v5 = object["inputDigest"], check251(v5) else { return false }
    guard let v6 = object["comparisonDigest"], check252(v6) else { return false }
    guard let v7 = object["resolution"], check253(v7) else { return false }
    guard let v8 = object["planContext"], check263(v8) else { return false }
    return true
}

private func check214(_ value: Any) -> Bool {
    return [check215(value) ? 1 : 0, check247(value) ? 1 : 0].reduce(0, +) == 1
}

private func check213(_ value: Any) -> Bool {
    return check214(value)
}

private func check210(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["phase"], check211(v2) else { return false }
    guard let v3 = object["direction"], check212(v3) else { return false }
    guard let v4 = object["payload"], check213(v4) else { return false }
    return true
}

private func check195(_ value: Any) -> Bool {
    return check196(value) && check210(value)
}

private func check194(_ value: Any) -> Bool {
    return check195(value)
}

private func check285(_ value: Any) -> Bool {
    return check197(value)
}

private func check287(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prepare"
}

private func check288(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

private func check293(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "comparison"
}

private func check294(_ value: Any) -> Bool {
    return check6(value)
}

private func check295(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

private func check296(_ value: Any) -> Bool {
    return check220(value)
}

private func check298(_ value: Any) -> Bool {
    return check223(value)
}

private func check299(_ value: Any) -> Bool {
    return check223(value)
}

private func check300(_ value: Any) -> Bool {
    return check223(value)
}

private func check301(_ value: Any) -> Bool {
    return check223(value)
}

private func check297(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["local","remote","baseLocal","baseRemote"] as [String])) else { return false }
    guard let v2 = object["local"], check298(v2) else { return false }
    guard let v3 = object["remote"], check299(v3) else { return false }
    if let v = object["baseLocal"], !check300(v) { return false }
    if let v = object["baseRemote"], !check301(v) { return false }
    return true
}

private func check303(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "identity"
}

private func check302(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind"] as [String])) else { return false }
    guard let v2 = object["kind"], check303(v2) else { return false }
    return true
}

private func check292(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","analysisID","analysisGeneration","inputDigest","representations","mapping"] as [String])) else { return false }
    guard let v2 = object["kind"], check293(v2) else { return false }
    guard let v3 = object["analysisID"], check294(v3) else { return false }
    guard let v4 = object["analysisGeneration"], check295(v4) else { return false }
    guard let v5 = object["inputDigest"], check296(v5) else { return false }
    guard let v6 = object["representations"], check297(v6) else { return false }
    guard let v7 = object["mapping"], check302(v7) else { return false }
    return true
}

private func check291(_ value: Any) -> Bool {
    return check292(value)
}

private func check305(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "no-change"
}

private func check306(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check304(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check305(v2) else { return false }
    guard let v3 = object["reason"], check306(v3) else { return false }
    return true
}

private func check308(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "blocked"
}

private func check309(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["unsupported","conflict","permission","invalid-input"].contains(text)
}

private func check310(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check307(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","code","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check308(v2) else { return false }
    guard let v3 = object["code"], check309(v3) else { return false }
    guard let v4 = object["reason"], check310(v4) else { return false }
    return true
}

private func check312(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "plan"
}

private func check315(_ value: Any) -> Bool {
    return check6(value)
}

private func check316(_ value: Any) -> Bool {
    return check6(value)
}

private func check317(_ value: Any) -> Bool {
    return check6(value)
}

private func check318(_ value: Any) -> Bool {
    return check11(value)
}

private func check319(_ value: Any) -> Bool {
    return check6(value)
}

private func check320(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 9007199254740991
}

private func check321(_ value: Any) -> Bool {
    return check220(value)
}

private func check322(_ value: Any) -> Bool {
    return check220(value)
}

private func check323(_ value: Any) -> Bool {
    return check6(value)
}

private func check324(_ value: Any) -> Bool {
    return check220(value)
}

private func check325(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","local","remote","both"].contains(text)
}

private func check326(_ value: Any) -> Bool {
    return check22(value)
}

private func check327(_ value: Any) -> Bool {
    return check22(value)
}

private func check328(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 4096
}

private func check330(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check329(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check330($0) }
}

private func check334(_ value: Any) -> Bool {
    return check6(value)
}

private func check335(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["create-document","update-document","upload-resource","attach-resource","update-title"].contains(text)
}

private func check339(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "fixed"
}

private func check340(_ value: Any) -> Bool {
    return check6(value)
}

private func check338(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","id"] as [String])) else { return false }
    guard let v2 = object["kind"], check339(v2) else { return false }
    guard let v3 = object["id"], check340(v3) else { return false }
    return true
}

private func check342(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "prior-result"
}

private func check343(_ value: Any) -> Bool {
    return check6(value)
}

private func check344(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "remoteID"
}

private func check341(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","childID","field"] as [String])) else { return false }
    guard let v2 = object["kind"], check342(v2) else { return false }
    guard let v3 = object["childID"], check343(v3) else { return false }
    guard let v4 = object["field"], check344(v4) else { return false }
    return true
}

private func check337(_ value: Any) -> Bool {
    return [check338(value) ? 1 : 0, check341(value) ? 1 : 0].reduce(0, +) == 1
}

private func check336(_ value: Any) -> Bool {
    return check337(value)
}

private func check346(_ value: Any) -> Bool {
    return check22(value)
}

private func check345(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check346($0) }
}

private func check350(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "fixed"
}

private func check351(_ value: Any) -> Bool {
    return check22(value)
}

private func check349(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","content"] as [String])) else { return false }
    guard let v2 = object["kind"], check350(v2) else { return false }
    guard let v3 = object["content"], check351(v3) else { return false }
    return true
}

private func check353(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "derived"
}

private func check355(_ value: Any) -> Bool {
    return check22(value)
}

private func check354(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check355($0) }
}

private func check356(_ value: Any) -> Bool {
    return check11(value)
}

private func check359(_ value: Any) -> Bool {
    return check6(value)
}

private func check361(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["remoteID","writtenVersion"].contains(text)
}

private func check360(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 2 else { return false }
    return items.allSatisfy { check361($0) }
}

private func check358(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","fields"] as [String])) else { return false }
    guard let v2 = object["childID"], check359(v2) else { return false }
    guard let v3 = object["fields"], check360(v3) else { return false }
    return true
}

private func check357(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check358($0) }
}

private func check362(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 1048576
}

private func check352(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["kind","sources","mappingVersion","predecessors","maximumBytes"] as [String])) else { return false }
    guard let v2 = object["kind"], check353(v2) else { return false }
    guard let v3 = object["sources"], check354(v3) else { return false }
    guard let v4 = object["mappingVersion"], check356(v4) else { return false }
    guard let v5 = object["predecessors"], check357(v5) else { return false }
    guard let v6 = object["maximumBytes"], check362(v6) else { return false }
    return true
}

private func check348(_ value: Any) -> Bool {
    return [check349(value) ? 1 : 0, check352(value) ? 1 : 0].reduce(0, +) == 1
}

private func check347(_ value: Any) -> Bool {
    return check348(value)
}

private func check363(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["GET","HEAD","POST","PUT","PATCH","DELETE"].contains(text)
}

private func check364(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check365(_ value: Any) -> Bool {
    return check270(value)
}

private func check366(_ value: Any) -> Bool {
    return check220(value)
}

private func check333(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["slotID","kind","target","sources","body","method","origin","precondition","parameterDigest"] as [String])) else { return false }
    guard let v2 = object["slotID"], check334(v2) else { return false }
    guard let v3 = object["kind"], check335(v3) else { return false }
    guard let v4 = object["target"], check336(v4) else { return false }
    guard let v5 = object["sources"], check345(v5) else { return false }
    guard let v6 = object["body"], check347(v6) else { return false }
    guard let v7 = object["method"], check363(v7) else { return false }
    guard let v8 = object["origin"], check364(v8) else { return false }
    guard let v9 = object["precondition"], check365(v9) else { return false }
    guard let v10 = object["parameterDigest"], check366(v10) else { return false }
    return true
}

private func check332(_ value: Any) -> Bool {
    return check333(value)
}

private func check331(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check332($0) }
}

private func check314(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["planID","operationID","integrationID","packageVersion","analysisID","analysisGeneration","inputDigest","comparisonDigest","resolutionID","resolutionDigest","effect","localCandidate","preparedContent","summary","losses","children"] as [String])) else { return false }
    guard let v2 = object["planID"], check315(v2) else { return false }
    guard let v3 = object["operationID"], check316(v3) else { return false }
    guard let v4 = object["integrationID"], check317(v4) else { return false }
    guard let v5 = object["packageVersion"], check318(v5) else { return false }
    guard let v6 = object["analysisID"], check319(v6) else { return false }
    guard let v7 = object["analysisGeneration"], check320(v7) else { return false }
    guard let v8 = object["inputDigest"], check321(v8) else { return false }
    guard let v9 = object["comparisonDigest"], check322(v9) else { return false }
    guard let v10 = object["resolutionID"], check323(v10) else { return false }
    guard let v11 = object["resolutionDigest"], check324(v11) else { return false }
    guard let v12 = object["effect"], check325(v12) else { return false }
    guard let v13 = object["localCandidate"], check326(v13) else { return false }
    guard let v14 = object["preparedContent"], check327(v14) else { return false }
    guard let v15 = object["summary"], check328(v15) else { return false }
    guard let v16 = object["losses"], check329(v16) else { return false }
    guard let v17 = object["children"], check331(v17) else { return false }
    return true
}

private func check313(_ value: Any) -> Bool {
    return check314(value)
}

private func check311(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","plan"] as [String])) else { return false }
    guard let v2 = object["status"], check312(v2) else { return false }
    guard let v3 = object["plan"], check313(v3) else { return false }
    return true
}

private func check290(_ value: Any) -> Bool {
    return [check291(value) ? 1 : 0, check304(value) ? 1 : 0, check307(value) ? 1 : 0, check311(value) ? 1 : 0].reduce(0, +) == 1
}

private func check289(_ value: Any) -> Bool {
    return check290(value)
}

private func check286(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["phase"], check287(v2) else { return false }
    guard let v3 = object["direction"], check288(v3) else { return false }
    guard let v4 = object["payload"], check289(v4) else { return false }
    return true
}

private func check284(_ value: Any) -> Bool {
    return check285(value) && check286(value)
}

private func check283(_ value: Any) -> Bool {
    return check284(value)
}

private func check369(_ value: Any) -> Bool {
    return check197(value)
}

private func check371(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "apply"
}

private func check372(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

private func check377(_ value: Any) -> Bool {
    return check314(value)
}

private func check382(_ value: Any) -> Bool {
    return check333(value)
}

private func check384(_ value: Any) -> Bool {
    return check6(value)
}

private func check383(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID"] as [String])) else { return false }
    guard let v2 = object["childID"], check384(v2) else { return false }
    return true
}

private func check381(_ value: Any) -> Bool {
    return check382(value) && check383(value)
}

private func check380(_ value: Any) -> Bool {
    return check381(value)
}

private func check379(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check380($0) }
}

private func check378(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["children"] as [String])) else { return false }
    guard let v2 = object["children"], check379(v2) else { return false }
    return true
}

private func check376(_ value: Any) -> Bool {
    return check377(value) && check378(value)
}

private func check375(_ value: Any) -> Bool {
    return check376(value)
}

private func check385(_ value: Any) -> Bool {
    return check381(value)
}

private func check389(_ value: Any) -> Bool {
    return check6(value)
}

private func check392(_ value: Any) -> Bool {
    return check6(value)
}

private func check393(_ value: Any) -> Bool {
    return check6(value)
}

private func check394(_ value: Any) -> Bool {
    return check220(value)
}

private func check395(_ value: Any) -> Bool {
    return check220(value)
}

private func check391(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["bindingID","childID","planDigest","resolvedParameterDigest"] as [String])) else { return false }
    guard let v2 = object["bindingID"], check392(v2) else { return false }
    guard let v3 = object["childID"], check393(v3) else { return false }
    guard let v4 = object["planDigest"], check394(v4) else { return false }
    guard let v5 = object["resolvedParameterDigest"], check395(v5) else { return false }
    return true
}

private func check390(_ value: Any) -> Bool {
    return check391(value)
}

private func check396(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["confirmed","not-written","unknown"].contains(text)
}

private func check397(_ value: Any) -> Bool {
    return check6(value)
}

private func check398(_ value: Any) -> Bool {
    return check11(value)
}

private func check399(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check400(_ value: Any) -> Bool {
    return check139(value)
}

private func check388(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","writeBinding","fact","remoteID","writtenVersion","reason","reconciliation"] as [String])) else { return false }
    guard let v2 = object["childID"], check389(v2) else { return false }
    if let v = object["writeBinding"], !check390(v) { return false }
    guard let v4 = object["fact"], check396(v4) else { return false }
    if let v = object["remoteID"], !check397(v) { return false }
    if let v = object["writtenVersion"], !check398(v) { return false }
    if let v = object["reason"], !check399(v) { return false }
    if let v = object["reconciliation"], !check400(v) { return false }
    return true
}

private func check387(_ value: Any) -> Bool {
    return check388(value)
}

private func check386(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check387($0) }
}

private func check374(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["plan","child","acceptedPredecessors"] as [String])) else { return false }
    guard let v2 = object["plan"], check375(v2) else { return false }
    guard let v3 = object["child"], check385(v3) else { return false }
    guard let v4 = object["acceptedPredecessors"], check386(v4) else { return false }
    return true
}

private func check373(_ value: Any) -> Bool {
    return check374(value)
}

private func check370(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["phase"], check371(v2) else { return false }
    guard let v3 = object["direction"], check372(v3) else { return false }
    guard let v4 = object["payload"], check373(v4) else { return false }
    return true
}

private func check368(_ value: Any) -> Bool {
    return check369(value) && check370(value)
}

private func check367(_ value: Any) -> Bool {
    return check368(value)
}

private func check403(_ value: Any) -> Bool {
    return check197(value)
}

private func check405(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "apply"
}

private func check406(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

private func check407(_ value: Any) -> Bool {
    return check388(value)
}

private func check404(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["phase"], check405(v2) else { return false }
    guard let v3 = object["direction"], check406(v3) else { return false }
    guard let v4 = object["payload"], check407(v4) else { return false }
    return true
}

private func check402(_ value: Any) -> Bool {
    return check403(value) && check404(value)
}

private func check401(_ value: Any) -> Bool {
    return check402(value)
}

private func check410(_ value: Any) -> Bool {
    return check197(value)
}

private func check412(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "verify"
}

private func check413(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "request"
}

private func check416(_ value: Any) -> Bool {
    return check376(value)
}

private func check420(_ value: Any) -> Bool {
    return check6(value)
}

private func check421(_ value: Any) -> Bool {
    return check220(value)
}

private func check422(_ value: Any) -> Bool {
    return check391(value)
}

private func check423(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["confirmed","not-written","unknown","not-started"].contains(text)
}

private func check419(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childID","parameterDigest","writeBinding","fact"] as [String])) else { return false }
    guard let v2 = object["childID"], check420(v2) else { return false }
    guard let v3 = object["parameterDigest"], check421(v3) else { return false }
    if let v = object["writeBinding"], !check422(v) { return false }
    guard let v5 = object["fact"], check423(v5) else { return false }
    return true
}

private func check418(_ value: Any) -> Bool {
    return check419(value)
}

private func check417(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check418($0) }
}

private func check424(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["saved","failed","not-required"].contains(text)
}

private func check415(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["plan","childFacts","localSave"] as [String])) else { return false }
    guard let v2 = object["plan"], check416(v2) else { return false }
    guard let v3 = object["childFacts"], check417(v3) else { return false }
    guard let v4 = object["localSave"], check424(v4) else { return false }
    return true
}

private func check414(_ value: Any) -> Bool {
    return check415(value)
}

private func check411(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["phase"], check412(v2) else { return false }
    guard let v3 = object["direction"], check413(v3) else { return false }
    guard let v4 = object["payload"], check414(v4) else { return false }
    return true
}

private func check409(_ value: Any) -> Bool {
    return check410(value) && check411(value)
}

private func check408(_ value: Any) -> Bool {
    return check409(value)
}

private func check427(_ value: Any) -> Bool {
    return check197(value)
}

private func check429(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "verify"
}

private func check430(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "response"
}

private func check434(_ value: Any) -> Bool {
    return check419(value)
}

private func check433(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check434($0) }
}

private func check435(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["matches-plan","changed","missing","unknown"].contains(text)
}

private func check436(_ value: Any) -> Bool {
    return check6(value)
}

private func check437(_ value: Any) -> Bool {
    return check11(value)
}

private func check438(_ value: Any) -> Bool {
    return check22(value)
}

private func check432(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["childFacts","currentTarget","remoteID","observedVersion","remoteSnapshot"] as [String])) else { return false }
    guard let v2 = object["childFacts"], check433(v2) else { return false }
    guard let v3 = object["currentTarget"], check435(v3) else { return false }
    if let v = object["remoteID"], !check436(v) { return false }
    if let v = object["observedVersion"], !check437(v) { return false }
    if let v = object["remoteSnapshot"], !check438(v) { return false }
    return true
}

private func check431(_ value: Any) -> Bool {
    return check432(value)
}

private func check428(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["phase","direction","payload"] as [String])) else { return false }
    guard let v2 = object["phase"], check429(v2) else { return false }
    guard let v3 = object["direction"], check430(v3) else { return false }
    guard let v4 = object["payload"], check431(v4) else { return false }
    return true
}

private func check426(_ value: Any) -> Bool {
    return check427(value) && check428(value)
}

private func check425(_ value: Any) -> Bool {
    return check426(value)
}

private func check0(_ value: Any) -> Bool {
    return [check1(value) ? 1 : 0, check43(value) ? 1 : 0, check95(value) ? 1 : 0, check115(value) ? 1 : 0, check150(value) ? 1 : 0, check171(value) ? 1 : 0, check194(value) ? 1 : 0, check283(value) ? 1 : 0, check367(value) ? 1 : 0, check401(value) ? 1 : 0, check408(value) ? 1 : 0, check425(value) ? 1 : 0].reduce(0, +) == 1
}

private func check441(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.readRange"
}

private func check442(_ value: Any) -> Bool {
    return check22(value)
}

private func check443(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check444(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 1 && d <= 32768
}

private func check440(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","reference","offset","length"] as [String])) else { return false }
    guard let v2 = object["service"], check441(v2) else { return false }
    guard let v3 = object["reference"], check442(v3) else { return false }
    guard let v4 = object["offset"], check443(v4) else { return false }
    guard let v5 = object["length"], check444(v5) else { return false }
    return true
}

private func check446(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.begin"
}

private func check447(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

private func check448(_ value: Any) -> Bool {
    return check11(value)
}

private func check449(_ value: Any) -> Bool {
    return check22(value)
}

private func check445(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","length","revision","source"] as [String])) else { return false }
    guard let v2 = object["service"], check446(v2) else { return false }
    guard let v3 = object["length"], check447(v3) else { return false }
    guard let v4 = object["revision"], check448(v4) else { return false }
    if let v = object["source"], !check449(v) { return false }
    return true
}

private func check451(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.append"
}

private func check452(_ value: Any) -> Bool {
    return check6(value)
}

private func check453(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check455(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 0 && text.unicodeScalars.count <= 43692
}

private func check454(_ value: Any) -> Bool {
    return check455(value)
}

private func check450(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","uploadID","offset","bytes"] as [String])) else { return false }
    guard let v2 = object["service"], check451(v2) else { return false }
    guard let v3 = object["uploadID"], check452(v3) else { return false }
    guard let v4 = object["offset"], check453(v4) else { return false }
    guard let v5 = object["bytes"], check454(v5) else { return false }
    return true
}

private func check457(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.commit"
}

private func check458(_ value: Any) -> Bool {
    return check6(value)
}

private func check456(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","uploadID"] as [String])) else { return false }
    guard let v2 = object["service"], check457(v2) else { return false }
    guard let v3 = object["uploadID"], check458(v3) else { return false }
    return true
}

private func check460(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "http"
}

private func check461(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check462(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["GET","HEAD","POST","PUT","PATCH","DELETE"].contains(text)
}

private func check466(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 128
}

private func check467(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 0 && text.unicodeScalars.count <= 1024
}

private func check465(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["name","value"] as [String])) else { return false }
    guard let v2 = object["name"], check466(v2) else { return false }
    guard let v3 = object["value"], check467(v3) else { return false }
    return true
}

private func check464(_ value: Any) -> Bool {
    return check465(value)
}

private func check463(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 16 else { return false }
    return items.allSatisfy { check464($0) }
}

private func check468(_ value: Any) -> Bool {
    return check22(value)
}

private func check469(_ value: Any) -> Bool {
    return check6(value)
}

private func check459(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service","url","method","headers","body","childID"] as [String])) else { return false }
    guard let v2 = object["service"], check460(v2) else { return false }
    guard let v3 = object["url"], check461(v3) else { return false }
    guard let v4 = object["method"], check462(v4) else { return false }
    guard let v5 = object["headers"], check463(v5) else { return false }
    if let v = object["body"], !check468(v) { return false }
    if let v = object["childID"], !check469(v) { return false }
    return true
}

private func check471(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "checkCancelled"
}

private func check470(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["service"] as [String])) else { return false }
    guard let v2 = object["service"], check471(v2) else { return false }
    return true
}

private func check439(_ value: Any) -> Bool {
    return [check440(value) ? 1 : 0, check445(value) ? 1 : 0, check450(value) ? 1 : 0, check456(value) ? 1 : 0, check459(value) ? 1 : 0, check470(value) ? 1 : 0].reduce(0, +) == 1
}

private func check474(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check475(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.readRange"
}

private func check476(_ value: Any) -> Bool {
    return check455(value)
}

private func check477(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 1048576
}

private func check473(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","bytes","totalBytes"] as [String])) else { return false }
    guard let v2 = object["status"], check474(v2) else { return false }
    guard let v3 = object["service"], check475(v3) else { return false }
    guard let v4 = object["bytes"], check476(v4) else { return false }
    guard let v5 = object["totalBytes"], check477(v5) else { return false }
    return true
}

private func check479(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check480(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.begin"
}

private func check481(_ value: Any) -> Bool {
    return check6(value)
}

private func check478(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","uploadID"] as [String])) else { return false }
    guard let v2 = object["status"], check479(v2) else { return false }
    guard let v3 = object["service"], check480(v3) else { return false }
    guard let v4 = object["uploadID"], check481(v4) else { return false }
    return true
}

private func check483(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check484(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.append"
}

private func check482(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service"] as [String])) else { return false }
    guard let v2 = object["status"], check483(v2) else { return false }
    guard let v3 = object["service"], check484(v3) else { return false }
    return true
}

private func check486(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check487(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "content.commit"
}

private func check488(_ value: Any) -> Bool {
    return check22(value)
}

private func check485(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","reference"] as [String])) else { return false }
    guard let v2 = object["status"], check486(v2) else { return false }
    guard let v3 = object["service"], check487(v3) else { return false }
    guard let v4 = object["reference"], check488(v4) else { return false }
    return true
}

private func check490(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check491(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "http"
}

private func check492(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["response","rejected","cancelled","timedOut","failed"].contains(text)
}

private func check493(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["notStarted","possiblySent"].contains(text)
}

private func check494(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 100 && d <= 599
}

private func check498(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["content-type","etag","last-modified","retry-after","x-operation-id"].contains(text)
}

private func check499(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 0 && text.unicodeScalars.count <= 1024
}

private func check497(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["name","value"] as [String])) else { return false }
    guard let v2 = object["name"], check498(v2) else { return false }
    guard let v3 = object["value"], check499(v3) else { return false }
    return true
}

private func check496(_ value: Any) -> Bool {
    return check497(value)
}

private func check495(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 16 else { return false }
    return items.allSatisfy { check496($0) }
}

private func check500(_ value: Any) -> Bool {
    return check22(value)
}

private func check501(_ value: Any) -> Bool {
    return check391(value)
}

private func check489(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service","result","sendState","httpStatus","headers","body","writeBinding"] as [String])) else { return false }
    guard let v2 = object["status"], check490(v2) else { return false }
    guard let v3 = object["service"], check491(v3) else { return false }
    guard let v4 = object["result"], check492(v4) else { return false }
    guard let v5 = object["sendState"], check493(v5) else { return false }
    if let v = object["httpStatus"], !check494(v) { return false }
    guard let v7 = object["headers"], check495(v7) else { return false }
    if let v = object["body"], !check500(v) { return false }
    if let v = object["writeBinding"], !check501(v) { return false }
    return true
}

private func check503(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "ok"
}

private func check504(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "checkCancelled"
}

private func check502(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","service"] as [String])) else { return false }
    guard let v2 = object["status"], check503(v2) else { return false }
    guard let v3 = object["service"], check504(v3) else { return false }
    return true
}

private func check506(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "error"
}

private func check507(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["invalid-input","unauthorized","cancelled","expired","budget","unavailable"].contains(text)
}

private func check505(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","code"] as [String])) else { return false }
    guard let v2 = object["status"], check506(v2) else { return false }
    guard let v3 = object["code"], check507(v3) else { return false }
    return true
}

private func check472(_ value: Any) -> Bool {
    return [check473(value) ? 1 : 0, check478(value) ? 1 : 0, check482(value) ? 1 : 0, check485(value) ? 1 : 0, check489(value) ? 1 : 0, check502(value) ? 1 : 0, check505(value) ? 1 : 0].reduce(0, +) == 1
}

private func check511(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check512(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check513(_ value: Any) -> Bool {
    return check6(value)
}

private func check514(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check515(_ value: Any) -> Bool {
    return check6(value)
}

private func check516(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check517(_ value: Any) -> Bool {
    return check6(value)
}

private func check518(_ value: Any) -> Bool {
    return check11(value)
}

private func check519(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "configuration.validate"
}

private func check526(_ value: Any) -> Bool {
    return check6(value)
}

private func check527(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check525(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","value"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check526(v2) else { return false }
    guard let v3 = object["value"], check527(v3) else { return false }
    return true
}

private func check529(_ value: Any) -> Bool {
    return check6(value)
}

private func check530(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check528(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","value"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check529(v2) else { return false }
    guard let v3 = object["value"], check530(v3) else { return false }
    return true
}

private func check524(_ value: Any) -> Bool {
    return [check525(value) ? 1 : 0, check528(value) ? 1 : 0].reduce(0, +) == 1
}

private func check523(_ value: Any) -> Bool {
    return check524(value)
}

private func check522(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check523($0) }
}

private func check531(_ value: Any) -> Bool {
    return check6(value)
}

private func check521(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["values","accountID"] as [String])) else { return false }
    guard let v2 = object["values"], check522(v2) else { return false }
    if let v = object["accountID"], !check531(v) { return false }
    return true
}

private func check520(_ value: Any) -> Bool {
    return check521(value)
}

private func check532(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check533(_ value: Any) -> Bool {
    return check6(value)
}

private func check535(_ value: Any) -> Bool {
    return check6(value)
}

private func check534(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check535($0) }
}

private func check510(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check511(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check512(v3) else { return false }
    guard let v4 = object["requestID"], check513(v4) else { return false }
    guard let v5 = object["generation"], check514(v5) else { return false }
    guard let v6 = object["installationID"], check515(v6) else { return false }
    guard let v7 = object["installationGeneration"], check516(v7) else { return false }
    guard let v8 = object["integrationID"], check517(v8) else { return false }
    guard let v9 = object["packageVersion"], check518(v9) else { return false }
    guard let v10 = object["provider"], check519(v10) else { return false }
    guard let v11 = object["payload"], check520(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check532(v12) else { return false }
    guard let v13 = object["cancellationID"], check533(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check534(v14) else { return false }
    return true
}

private func check509(_ value: Any) -> Bool {
    return check510(value)
}

private func check538(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check539(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check540(_ value: Any) -> Bool {
    return check6(value)
}

private func check541(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check542(_ value: Any) -> Bool {
    return check6(value)
}

private func check543(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check544(_ value: Any) -> Bool {
    return check6(value)
}

private func check545(_ value: Any) -> Bool {
    return check11(value)
}

private func check546(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "account.resolve"
}

private func check549(_ value: Any) -> Bool {
    return check6(value)
}

private func check550(_ value: Any) -> Bool {
    return check6(value)
}

private func check548(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["accountID","methodID"] as [String])) else { return false }
    guard let v2 = object["accountID"], check549(v2) else { return false }
    guard let v3 = object["methodID"], check550(v3) else { return false }
    return true
}

private func check547(_ value: Any) -> Bool {
    return check548(value)
}

private func check551(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check552(_ value: Any) -> Bool {
    return check6(value)
}

private func check554(_ value: Any) -> Bool {
    return check6(value)
}

private func check553(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check554($0) }
}

private func check537(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check538(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check539(v3) else { return false }
    guard let v4 = object["requestID"], check540(v4) else { return false }
    guard let v5 = object["generation"], check541(v5) else { return false }
    guard let v6 = object["installationID"], check542(v6) else { return false }
    guard let v7 = object["installationGeneration"], check543(v7) else { return false }
    guard let v8 = object["integrationID"], check544(v8) else { return false }
    guard let v9 = object["packageVersion"], check545(v9) else { return false }
    guard let v10 = object["provider"], check546(v10) else { return false }
    guard let v11 = object["payload"], check547(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check551(v12) else { return false }
    guard let v13 = object["cancellationID"], check552(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check553(v14) else { return false }
    return true
}

private func check536(_ value: Any) -> Bool {
    return check537(value)
}

private func check557(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check558(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check559(_ value: Any) -> Bool {
    return check6(value)
}

private func check560(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check561(_ value: Any) -> Bool {
    return check6(value)
}

private func check562(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check563(_ value: Any) -> Bool {
    return check6(value)
}

private func check564(_ value: Any) -> Bool {
    return check11(value)
}

private func check565(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "locations.query"
}

private func check568(_ value: Any) -> Bool {
    return check6(value)
}

private func check570(_ value: Any) -> Bool {
    return check524(value)
}

private func check569(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check570($0) }
}

private func check571(_ value: Any) -> Bool {
    return check6(value)
}

private func check572(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check573(_ value: Any) -> Bool {
    return check6(value)
}

private func check574(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check567(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","values","accountID","search","parentID","cursor"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check568(v2) else { return false }
    guard let v3 = object["values"], check569(v3) else { return false }
    if let v = object["accountID"], !check571(v) { return false }
    if let v = object["search"], !check572(v) { return false }
    if let v = object["parentID"], !check573(v) { return false }
    if let v = object["cursor"], !check574(v) { return false }
    return true
}

private func check566(_ value: Any) -> Bool {
    return check567(value)
}

private func check575(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check576(_ value: Any) -> Bool {
    return check6(value)
}

private func check578(_ value: Any) -> Bool {
    return check6(value)
}

private func check577(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check578($0) }
}

private func check556(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check557(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check558(v3) else { return false }
    guard let v4 = object["requestID"], check559(v4) else { return false }
    guard let v5 = object["generation"], check560(v5) else { return false }
    guard let v6 = object["installationID"], check561(v6) else { return false }
    guard let v7 = object["installationGeneration"], check562(v7) else { return false }
    guard let v8 = object["integrationID"], check563(v8) else { return false }
    guard let v9 = object["packageVersion"], check564(v9) else { return false }
    guard let v10 = object["provider"], check565(v10) else { return false }
    guard let v11 = object["payload"], check566(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check575(v12) else { return false }
    guard let v13 = object["cancellationID"], check576(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check577(v14) else { return false }
    return true
}

private func check555(_ value: Any) -> Bool {
    return check556(value)
}

private func check581(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check582(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check583(_ value: Any) -> Bool {
    return check6(value)
}

private func check584(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check585(_ value: Any) -> Bool {
    return check6(value)
}

private func check586(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check587(_ value: Any) -> Bool {
    return check6(value)
}

private func check588(_ value: Any) -> Bool {
    return check11(value)
}

private func check589(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "remote.read"
}

private func check592(_ value: Any) -> Bool {
    return check6(value)
}

private func check594(_ value: Any) -> Bool {
    return check524(value)
}

private func check593(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check594($0) }
}

private func check595(_ value: Any) -> Bool {
    return check6(value)
}

private func check596(_ value: Any) -> Bool {
    return check11(value)
}

private func check591(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["targetID","values","accountID","expectedRevision"] as [String])) else { return false }
    guard let v2 = object["targetID"], check592(v2) else { return false }
    guard let v3 = object["values"], check593(v3) else { return false }
    if let v = object["accountID"], !check595(v) { return false }
    if let v = object["expectedRevision"], !check596(v) { return false }
    return true
}

private func check590(_ value: Any) -> Bool {
    return check591(value)
}

private func check597(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check598(_ value: Any) -> Bool {
    return check6(value)
}

private func check600(_ value: Any) -> Bool {
    return check6(value)
}

private func check599(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check600($0) }
}

private func check580(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload","deadlineEpochMilliseconds","cancellationID","capabilityReferences"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check581(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check582(v3) else { return false }
    guard let v4 = object["requestID"], check583(v4) else { return false }
    guard let v5 = object["generation"], check584(v5) else { return false }
    guard let v6 = object["installationID"], check585(v6) else { return false }
    guard let v7 = object["installationGeneration"], check586(v7) else { return false }
    guard let v8 = object["integrationID"], check587(v8) else { return false }
    guard let v9 = object["packageVersion"], check588(v9) else { return false }
    guard let v10 = object["provider"], check589(v10) else { return false }
    guard let v11 = object["payload"], check590(v11) else { return false }
    guard let v12 = object["deadlineEpochMilliseconds"], check597(v12) else { return false }
    guard let v13 = object["cancellationID"], check598(v13) else { return false }
    guard let v14 = object["capabilityReferences"], check599(v14) else { return false }
    return true
}

private func check579(_ value: Any) -> Bool {
    return check580(value)
}

private func check508(_ value: Any) -> Bool {
    return [check509(value) ? 1 : 0, check536(value) ? 1 : 0, check555(value) ? 1 : 0, check579(value) ? 1 : 0].reduce(0, +) == 1
}

private func check604(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check605(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check606(_ value: Any) -> Bool {
    return check6(value)
}

private func check607(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check608(_ value: Any) -> Bool {
    return check6(value)
}

private func check609(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check610(_ value: Any) -> Bool {
    return check6(value)
}

private func check611(_ value: Any) -> Bool {
    return check11(value)
}

private func check612(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "configuration.validate"
}

private func check618(_ value: Any) -> Bool {
    return check6(value)
}

private func check619(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["required","invalid","unavailable","permission-denied"].contains(text)
}

private func check620(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check617(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fieldID","code","message"] as [String])) else { return false }
    guard let v2 = object["fieldID"], check618(v2) else { return false }
    guard let v3 = object["code"], check619(v3) else { return false }
    guard let v4 = object["message"], check620(v4) else { return false }
    return true
}

private func check616(_ value: Any) -> Bool {
    return check617(value)
}

private func check615(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check616($0) }
}

private func check614(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["errors"] as [String])) else { return false }
    guard let v2 = object["errors"], check615(v2) else { return false }
    return true
}

private func check613(_ value: Any) -> Bool {
    return check614(value)
}

private func check603(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check604(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check605(v3) else { return false }
    guard let v4 = object["requestID"], check606(v4) else { return false }
    guard let v5 = object["generation"], check607(v5) else { return false }
    guard let v6 = object["installationID"], check608(v6) else { return false }
    guard let v7 = object["installationGeneration"], check609(v7) else { return false }
    guard let v8 = object["integrationID"], check610(v8) else { return false }
    guard let v9 = object["packageVersion"], check611(v9) else { return false }
    guard let v10 = object["provider"], check612(v10) else { return false }
    guard let v11 = object["payload"], check613(v11) else { return false }
    return true
}

private func check602(_ value: Any) -> Bool {
    return check603(value)
}

private func check623(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check624(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check625(_ value: Any) -> Bool {
    return check6(value)
}

private func check626(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check627(_ value: Any) -> Bool {
    return check6(value)
}

private func check628(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check629(_ value: Any) -> Bool {
    return check6(value)
}

private func check630(_ value: Any) -> Bool {
    return check11(value)
}

private func check631(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "account.resolve"
}

private func check636(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "connected"
}

private func check637(_ value: Any) -> Bool {
    return check6(value)
}

private func check638(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check635(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","subjectID","displayName"] as [String])) else { return false }
    guard let v2 = object["status"], check636(v2) else { return false }
    guard let v3 = object["subjectID"], check637(v3) else { return false }
    guard let v4 = object["displayName"], check638(v4) else { return false }
    return true
}

private func check634(_ value: Any) -> Bool {
    return check635(value)
}

private func check641(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "unavailable"
}

private func check642(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["not-found","permission-denied","authentication-required","unsupported","changed"].contains(text)
}

private func check640(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","reason"] as [String])) else { return false }
    guard let v2 = object["status"], check641(v2) else { return false }
    guard let v3 = object["reason"], check642(v3) else { return false }
    return true
}

private func check639(_ value: Any) -> Bool {
    return check640(value)
}

private func check633(_ value: Any) -> Bool {
    return [check634(value) ? 1 : 0, check639(value) ? 1 : 0].reduce(0, +) == 1
}

private func check632(_ value: Any) -> Bool {
    return check633(value)
}

private func check622(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check623(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check624(v3) else { return false }
    guard let v4 = object["requestID"], check625(v4) else { return false }
    guard let v5 = object["generation"], check626(v5) else { return false }
    guard let v6 = object["installationID"], check627(v6) else { return false }
    guard let v7 = object["installationGeneration"], check628(v7) else { return false }
    guard let v8 = object["integrationID"], check629(v8) else { return false }
    guard let v9 = object["packageVersion"], check630(v9) else { return false }
    guard let v10 = object["provider"], check631(v10) else { return false }
    guard let v11 = object["payload"], check632(v11) else { return false }
    return true
}

private func check621(_ value: Any) -> Bool {
    return check622(value)
}

private func check645(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check646(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check647(_ value: Any) -> Bool {
    return check6(value)
}

private func check648(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check649(_ value: Any) -> Bool {
    return check6(value)
}

private func check650(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check651(_ value: Any) -> Bool {
    return check6(value)
}

private func check652(_ value: Any) -> Bool {
    return check11(value)
}

private func check653(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "locations.query"
}

private func check659(_ value: Any) -> Bool {
    return check6(value)
}

private func check660(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check661(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check662(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check663(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check664(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 1024
}

private func check658(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","name","description","expandable","selectable","unavailableReason"] as [String])) else { return false }
    guard let v2 = object["id"], check659(v2) else { return false }
    guard let v3 = object["name"], check660(v3) else { return false }
    if let v = object["description"], !check661(v) { return false }
    guard let v5 = object["expandable"], check662(v5) else { return false }
    guard let v6 = object["selectable"], check663(v6) else { return false }
    if let v = object["unavailableReason"], !check664(v) { return false }
    return true
}

private func check657(_ value: Any) -> Bool {
    return check658(value)
}

private func check656(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 100 else { return false }
    return items.allSatisfy { check657($0) }
}

private func check665(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check655(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["items","nextCursor"] as [String])) else { return false }
    guard let v2 = object["items"], check656(v2) else { return false }
    if let v = object["nextCursor"], !check665(v) { return false }
    return true
}

private func check654(_ value: Any) -> Bool {
    return check655(value)
}

private func check644(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check645(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check646(v3) else { return false }
    guard let v4 = object["requestID"], check647(v4) else { return false }
    guard let v5 = object["generation"], check648(v5) else { return false }
    guard let v6 = object["installationID"], check649(v6) else { return false }
    guard let v7 = object["installationGeneration"], check650(v7) else { return false }
    guard let v8 = object["integrationID"], check651(v8) else { return false }
    guard let v9 = object["packageVersion"], check652(v9) else { return false }
    guard let v10 = object["provider"], check653(v10) else { return false }
    guard let v11 = object["payload"], check654(v11) else { return false }
    return true
}

private func check643(_ value: Any) -> Bool {
    return check644(value)
}

private func check668(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check669(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "1"
}

private func check670(_ value: Any) -> Bool {
    return check6(value)
}

private func check671(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check672(_ value: Any) -> Bool {
    return check6(value)
}

private func check673(_ value: Any) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    let d = n.doubleValue
    return d.isFinite && d.rounded() == d && d >= 0 && d <= 9007199254740991
}

private func check674(_ value: Any) -> Bool {
    return check6(value)
}

private func check675(_ value: Any) -> Bool {
    return check11(value)
}

private func check676(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "remote.read"
}

private func check681(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "snapshot"
}

private func check682(_ value: Any) -> Bool {
    return check6(value)
}

private func check683(_ value: Any) -> Bool {
    return check11(value)
}

private func check684(_ value: Any) -> Bool {
    return check22(value)
}

private func check680(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["status","remoteID","revision","content"] as [String])) else { return false }
    guard let v2 = object["status"], check681(v2) else { return false }
    guard let v3 = object["remoteID"], check682(v3) else { return false }
    guard let v4 = object["revision"], check683(v4) else { return false }
    guard let v5 = object["content"], check684(v5) else { return false }
    return true
}

private func check679(_ value: Any) -> Bool {
    return check680(value)
}

private func check685(_ value: Any) -> Bool {
    return check640(value)
}

private func check678(_ value: Any) -> Bool {
    return [check679(value) ? 1 : 0, check685(value) ? 1 : 0].reduce(0, +) == 1
}

private func check677(_ value: Any) -> Bool {
    return check678(value)
}

private func check667(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["protocolVersion","hostAPIVersion","requestID","generation","installationID","installationGeneration","integrationID","packageVersion","provider","payload"] as [String])) else { return false }
    guard let v2 = object["protocolVersion"], check668(v2) else { return false }
    guard let v3 = object["hostAPIVersion"], check669(v3) else { return false }
    guard let v4 = object["requestID"], check670(v4) else { return false }
    guard let v5 = object["generation"], check671(v5) else { return false }
    guard let v6 = object["installationID"], check672(v6) else { return false }
    guard let v7 = object["installationGeneration"], check673(v7) else { return false }
    guard let v8 = object["integrationID"], check674(v8) else { return false }
    guard let v9 = object["packageVersion"], check675(v9) else { return false }
    guard let v10 = object["provider"], check676(v10) else { return false }
    guard let v11 = object["payload"], check677(v11) else { return false }
    return true
}

private func check666(_ value: Any) -> Bool {
    return check667(value)
}

private func check601(_ value: Any) -> Bool {
    return [check602(value) ? 1 : 0, check621(value) ? 1 : 0, check643(value) ? 1 : 0, check666(value) ? 1 : 0].reduce(0, +) == 1
}

private func check687(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","host-account"].contains(text)
}

private func check689(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check688(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check689($0) }
}

private func check697(_ value: Any) -> Bool {
    return check6(value)
}

private func check698(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check699(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check700(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check702(_ value: Any) -> Bool {
    return check6(value)
}

private func check701(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check702($0) }
}

private func check703(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "text"
}

private func check704(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check696(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default"] as [String])) else { return false }
    guard let v2 = object["id"], check697(v2) else { return false }
    guard let v3 = object["role"], check698(v3) else { return false }
    guard let v4 = object["label"], check699(v4) else { return false }
    guard let v5 = object["required"], check700(v5) else { return false }
    if let v = object["dependsOn"], !check701(v) { return false }
    guard let v7 = object["kind"], check703(v7) else { return false }
    if let v = object["default"], !check704(v) { return false }
    return true
}

private func check695(_ value: Any) -> Bool {
    return check696(value)
}

private func check707(_ value: Any) -> Bool {
    return check6(value)
}

private func check708(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check709(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check710(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check712(_ value: Any) -> Bool {
    return check6(value)
}

private func check711(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check712($0) }
}

private func check713(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "url"
}

private func check714(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check706(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default"] as [String])) else { return false }
    guard let v2 = object["id"], check707(v2) else { return false }
    guard let v3 = object["role"], check708(v3) else { return false }
    guard let v4 = object["label"], check709(v4) else { return false }
    guard let v5 = object["required"], check710(v5) else { return false }
    if let v = object["dependsOn"], !check711(v) { return false }
    guard let v7 = object["kind"], check713(v7) else { return false }
    if let v = object["default"], !check714(v) { return false }
    return true
}

private func check705(_ value: Any) -> Bool {
    return check706(value)
}

private func check717(_ value: Any) -> Bool {
    return check6(value)
}

private func check718(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check719(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check720(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check722(_ value: Any) -> Bool {
    return check6(value)
}

private func check721(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check722($0) }
}

private func check723(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "choice"
}

private func check724(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check728(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check729(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check727(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["value","label"] as [String])) else { return false }
    guard let v2 = object["value"], check728(v2) else { return false }
    guard let v3 = object["label"], check729(v3) else { return false }
    return true
}

private func check726(_ value: Any) -> Bool {
    return check727(value)
}

private func check725(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 64 else { return false }
    return items.allSatisfy { check726($0) }
}

private func check716(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default","options"] as [String])) else { return false }
    guard let v2 = object["id"], check717(v2) else { return false }
    guard let v3 = object["role"], check718(v3) else { return false }
    guard let v4 = object["label"], check719(v4) else { return false }
    guard let v5 = object["required"], check720(v5) else { return false }
    if let v = object["dependsOn"], !check721(v) { return false }
    guard let v7 = object["kind"], check723(v7) else { return false }
    if let v = object["default"], !check724(v) { return false }
    guard let v9 = object["options"], check725(v9) else { return false }
    return true
}

private func check715(_ value: Any) -> Bool {
    return check716(value)
}

private func check732(_ value: Any) -> Bool {
    return check6(value)
}

private func check733(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check734(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check735(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check737(_ value: Any) -> Bool {
    return check6(value)
}

private func check736(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check737($0) }
}

private func check738(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "boolean"
}

private func check739(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check731(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind","default"] as [String])) else { return false }
    guard let v2 = object["id"], check732(v2) else { return false }
    guard let v3 = object["role"], check733(v3) else { return false }
    guard let v4 = object["label"], check734(v4) else { return false }
    guard let v5 = object["required"], check735(v5) else { return false }
    if let v = object["dependsOn"], !check736(v) { return false }
    guard let v7 = object["kind"], check738(v7) else { return false }
    if let v = object["default"], !check739(v) { return false }
    return true
}

private func check730(_ value: Any) -> Bool {
    return check731(value)
}

private func check742(_ value: Any) -> Bool {
    return check6(value)
}

private func check743(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["title","location","mode","resource-policy","alias","extension"].contains(text)
}

private func check744(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check745(_ value: Any) -> Bool {
    return value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID()
}

private func check747(_ value: Any) -> Bool {
    return check6(value)
}

private func check746(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check747($0) }
}

private func check748(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "location"
}

private func check741(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","role","label","required","dependsOn","kind"] as [String])) else { return false }
    guard let v2 = object["id"], check742(v2) else { return false }
    guard let v3 = object["role"], check743(v3) else { return false }
    guard let v4 = object["label"], check744(v4) else { return false }
    guard let v5 = object["required"], check745(v5) else { return false }
    if let v = object["dependsOn"], !check746(v) { return false }
    guard let v7 = object["kind"], check748(v7) else { return false }
    return true
}

private func check740(_ value: Any) -> Bool {
    return check741(value)
}

private func check694(_ value: Any) -> Bool {
    return [check695(value) ? 1 : 0, check705(value) ? 1 : 0, check715(value) ? 1 : 0, check730(value) ? 1 : 0, check740(value) ? 1 : 0].reduce(0, +) == 1
}

private func check693(_ value: Any) -> Bool {
    return check694(value)
}

private func check692(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check693($0) }
}

private func check691(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["fields"] as [String])) else { return false }
    guard let v2 = object["fields"], check692(v2) else { return false }
    return true
}

private func check690(_ value: Any) -> Bool {
    return check691(value)
}

private func check755(_ value: Any) -> Bool {
    return check6(value)
}

private func check756(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "bearer-token"
}

private func check757(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check754(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","kind","label"] as [String])) else { return false }
    guard let v2 = object["id"], check755(v2) else { return false }
    guard let v3 = object["kind"], check756(v3) else { return false }
    guard let v4 = object["label"], check757(v4) else { return false }
    return true
}

private func check753(_ value: Any) -> Bool {
    return check754(value)
}

private func check760(_ value: Any) -> Bool {
    return check6(value)
}

private func check761(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "oauth2"
}

private func check762(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check763(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check764(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check765(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 2048
}

private func check767(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check766(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 32 else { return false }
    return items.allSatisfy { check767($0) }
}

private func check768(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["form","json"].contains(text)
}

private func check769(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["none","body","basic"].contains(text)
}

private func check770(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text == "S256"
}

private func check771(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return ["public-client","user-application"].contains(text)
}

private func check772(_ value: Any) -> Bool {
    guard let text = value as? String else { return false }
    return text.unicodeScalars.count >= 1 && text.unicodeScalars.count <= 256
}

private func check759(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["id","kind","label","authorizationEndpoint","tokenEndpoint","refreshEndpoint","scopes","tokenRequestEncoding","clientAuthentication","pkce","clientConfiguration","clientID"] as [String])) else { return false }
    guard let v2 = object["id"], check760(v2) else { return false }
    guard let v3 = object["kind"], check761(v3) else { return false }
    guard let v4 = object["label"], check762(v4) else { return false }
    guard let v5 = object["authorizationEndpoint"], check763(v5) else { return false }
    guard let v6 = object["tokenEndpoint"], check764(v6) else { return false }
    if let v = object["refreshEndpoint"], !check765(v) { return false }
    guard let v8 = object["scopes"], check766(v8) else { return false }
    guard let v9 = object["tokenRequestEncoding"], check768(v9) else { return false }
    guard let v10 = object["clientAuthentication"], check769(v10) else { return false }
    guard let v11 = object["pkce"], check770(v11) else { return false }
    guard let v12 = object["clientConfiguration"], check771(v12) else { return false }
    if let v = object["clientID"], !check772(v) { return false }
    return true
}

private func check758(_ value: Any) -> Bool {
    return check759(value)
}

private func check752(_ value: Any) -> Bool {
    return [check753(value) ? 1 : 0, check758(value) ? 1 : 0].reduce(0, +) == 1
}

private func check751(_ value: Any) -> Bool {
    guard let items = value as? [Any], items.count <= 8 else { return false }
    return items.allSatisfy { check752($0) }
}

private func check750(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["methods"] as [String])) else { return false }
    guard let v2 = object["methods"], check751(v2) else { return false }
    return true
}

private func check749(_ value: Any) -> Bool {
    return check750(value)
}

private func check686(_ value: Any) -> Bool {
    guard let object = value as? [String: Any] else { return false }
    guard Set(object.keys).isSubset(of: Set(["authentication","networkOrigins","configuration","account"] as [String])) else { return false }
    guard let v2 = object["authentication"], check687(v2) else { return false }
    guard let v3 = object["networkOrigins"], check688(v3) else { return false }
    if let v = object["configuration"], !check690(v) { return false }
    if let v = object["account"], !check749(v) { return false }
    return true
}
