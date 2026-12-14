import Foundation
import IntegrationProtocol

struct Fixture: Decodable {
    let name: String
    let json: String
    let valid: Bool
}

struct Result: Encodable {
    let name: String
    let expected: Bool
    let accepted: Bool
}

let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let fixtures = try JSONDecoder().decode([Fixture].self, from: data)
var results: [Result] = []
for fixture in fixtures {
    let accepted: Bool
    do {
        _ = try ValidatedEnvelope(data: Data(fixture.json.utf8))
        accepted = true
    } catch {
        accepted = false
    }
    results.append(Result(name: fixture.name, expected: fixture.valid, accepted: accepted))
}
let output = try JSONEncoder().encode(results)
print(String(decoding: output, as: UTF8.self))
if results.contains(where: { $0.accepted != $0.expected }) { exit(1) }
