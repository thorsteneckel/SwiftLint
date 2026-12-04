import Foundation
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct NetworkJSONClassSelectionRuleTests {
    #if canImport(Darwin)
    @Test
    func requiresNetworkBytesAndUnrestrictedConstruction() throws {
        let config = try #require(makeConfig(nil, NetworkJSONClassSelectionRule.identifier))
        let file = Example(code: """
            import Foundation
            protocol WireRecord: AnyObject { init() }
            func inspect() async throws -> WireRecord? {
                let url = URL(string: "https://example.invalid/fixture")!
                let (bytes, _) = try await URLSession.shared.data(from: url)
                guard let object = try JSONSerialization.jsonObject(with: bytes) as? [String: String],
                      let name = object["type"],
                      let model = NSClassFromString(name) as? WireRecord.Type else { return nil }
                return model.init()
            }
            """)
        let jsonDecoder = file.with(code: file.code.replacingOccurrences(
            of: "guard let object = try JSONSerialization.jsonObject(with: bytes) as? [String: String],",
            with: "let object = try JSONDecoder().decode([String: String].self, from: bytes)\n    guard"
        ))
        let guarded = file.with(code: file.code.replacingOccurrences(
            of: "let model =", with: #"name == "Example.Record", let model ="#
        ))
        let local = file.with(code: file.code.replacingOccurrences(
            of: "https://example.invalid/fixture", with: "file:///tmp/fixture"
        ))
        #expect(violations(file, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [8])
        #expect(violations(jsonDecoder, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [9])
        #expect(violations(guarded, config: config, requiresFileOnDisk: true).isEmpty)
        #expect(violations(local, config: config, requiresFileOnDisk: true).isEmpty)
    }
    #endif
}
