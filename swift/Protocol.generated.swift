import Foundation
import CoreFoundation

public enum ProtocolValidationError: Error { case invalidEnvelope }
public struct ValidatedEnvelope {
    public let json: [String: Any]
    public init(data: Data) throws {
        guard data.count <= 65536 else { throw ProtocolValidationError.invalidEnvelope }
        let value = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        func depth(_ value: Any) -> Int {
            if let o = value as? [String: Any] { return 1 + (o.values.map(depth).max() ?? 0) }
            if let a = value as? [Any] { return 1 + (a.map(depth).max() ?? 0) }
            return 0
        }
        guard depth(value) <= 16, check0(value), let object = value as? [String: Any] else { throw ProtocolValidationError.invalidEnvelope }
        self.json = object
    }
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
