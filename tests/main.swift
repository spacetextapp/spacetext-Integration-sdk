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
