import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct WildcardListenerAddressRuleTests {
    #if canImport(Network)
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesWildcardAndRestrictedLocalParameters() throws {
        let path = URL.cwd.appending(path: "Listener.swift")
        let code = """
            import Network
            func plain() throws -> NWListener { try NWListener(using: .tcp) }
            func published() throws -> NWListener { try NWListener(using: .udp) }
            func explicit() throws -> NWListener {
                let parameters = NWParameters.tcp
                parameters.requiredLocalEndpoint = .hostPort(host: "::", port: 9000)
                return try NWListener(using: parameters)
            }
            func local() throws -> NWListener {
                let parameters = NWParameters.tcp
                parameters.requiredLocalEndpoint = .hostPort(host: "::1", port: 9000)
                return try NWListener(using: parameters)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let publicServices = ["public_listener_factories": ["Fixture.published()"]]
        let rule = try WildcardListenerAddressRule(configuration: publicServices)
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [2, 7])
    }
    #endif
}
