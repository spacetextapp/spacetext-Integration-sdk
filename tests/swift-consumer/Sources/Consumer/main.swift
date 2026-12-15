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
struct ProviderFixture: Decodable {
    let name: String
    let kind: String
    let json: String
    let valid: Bool
}
let providerData = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
let providerFixtures = try JSONDecoder().decode([ProviderFixture].self, from: providerData)
for fixture in providerFixtures {
    let accepted: Bool
    do {
        if fixture.kind == "request" { _ = try ValidatedProviderRequest(data: Data(fixture.json.utf8)) }
        else { _ = try ValidatedProviderResponse(data: Data(fixture.json.utf8)) }
        accepted = true
    } catch { accepted = false }
    results.append(Result(name: "provider: " + fixture.name, expected: fixture.valid, accepted: accepted))
}
let semanticData = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]))
let semanticFixtures = try JSONDecoder().decode([Fixture].self, from: semanticData)
for fixture in semanticFixtures {
    let accepted: Bool
    do { _ = try ValidatedProviderDeclarations(data: Data(fixture.json.utf8)); accepted = true }
    catch { accepted = false }
    results.append(Result(name: "semantic: " + fixture.name, expected: fixture.valid, accepted: accepted))
}
let output = try JSONEncoder().encode(results)
print(String(decoding: output, as: UTF8.self))
if results.contains(where: { $0.accepted != $0.expected }) { exit(1) }
