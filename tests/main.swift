import Foundation
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let cases = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
var failures = 0
for fixture in cases {
    let accepted: Bool
    do {
        _ = try ValidatedEnvelope(data: (fixture["json"] as! String).data(using: .utf8)!)
        accepted = true
    } catch { accepted = false }
    if accepted != fixture["valid"] as! Bool {
        print("FAIL: \(fixture["name"]!)")
        failures += 1
    }
}
if failures > 0 { exit(1) }
print("Swift contract fixtures: \(cases.count) passed")

let serviceURL = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("host-services.json")
let serviceCases = try JSONSerialization.jsonObject(with: Data(contentsOf: serviceURL)) as! [[String: Any]]
for fixture in serviceCases {
    let input = (fixture["json"] as! String).data(using: .utf8)!
    let accepted: Bool
    do {
        if fixture["kind"] as! String == "request" { _ = try ValidatedHostServiceRequest(data: input) }
        else { _ = try ValidatedHostServiceResponse(data: input) }
        accepted = true
    } catch { accepted = false }
    if accepted != fixture["valid"] as! Bool { print("FAIL service: \(fixture["name"]!)"); failures += 1 }
    if (try? ValidatedEnvelope(data: input)) != nil { failures += 1 }
}
if failures > 0 { exit(1) }
print("Swift host service fixtures: \(serviceCases.count) passed")

let rawURL = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("wire-bytes.json")
let rawCases = try JSONSerialization.jsonObject(with: Data(contentsOf: rawURL)) as! [[String: Any]]
for fixture in rawCases {
    let input = Data(base64Encoded: fixture["bytesBase64"] as! String)!
    let kind = fixture["kind"] as! String
    let accepted: Bool
    do {
        if kind.hasPrefix("stage-") { _ = try ValidatedEnvelope(data: input) }
        else if kind == "service-request" { _ = try ValidatedHostServiceRequest(data: input) }
        else { _ = try ValidatedHostServiceResponse(data: input) }
        accepted = true
    } catch is ProtocolValidationError { accepted = false }
    catch { accepted = false; print("FAIL raw error type: \(fixture["name"]!)"); failures += 1 }
    if accepted != fixture["valid"] as! Bool { print("FAIL raw: \(fixture["name"]!)"); failures += 1 }
}
if failures > 0 { exit(1) }
print("Swift raw wire fixtures: \(rawCases.count) passed")
