import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UndifferentiatedThrownErrorRuleTests {
    #if os(macOS)
        @Test
        func findsOnlyEmptyDirectlyConstructedFoundationErrors() throws {
            let config = try #require(makeConfig(["severity": "error"], "undifferentiated_thrown_error"))
            let source = #"""
                import Foundation
                func blank() throws { throw NSError(domain: "", code: 0) }
                func alias() throws {
                    let domain = ""
                    let zero = 0x00
                    let info: [String: Any] = [:]
                    throw Foundation.NSError(domain: domain, code: zero, userInfo: info)
                }
                func nilInfo() throws { throw NSError(domain: "", code: -0, userInfo: nil) }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [2, 7, 9])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func preservesDocumentedCodesContextForwardingAndLookalikes() throws {
            let config = try #require(makeConfig(["severity": "error"], "undifferentiated_thrown_error"))
            let source = #"""
                import Foundation
                func preserve(_ error: NSError, _ domain: String, _ details: [String: Any]) throws {
                    guard error.domain == domain else { throw error }
                    if domain.isEmpty { throw NSError(domain: domain, code: 0) }
                    if error.code == 6 { throw NSError(domain: "", code: 7) }
                    if error.code == 7 { throw NSError(domain: "", code: 0, userInfo: details) }
                    if error.code == 8 { throw NSError(domain: "com.example.status", code: 0) }
                    throw NSError(domain: "", code: 0, userInfo: [NSUnderlyingErrorKey: error])
                }
                struct Local: Error { init(domain: String, code: Int, userInfo: [String: Any]?) {} }
                func factory() throws { throw Local(domain: "", code: 0, userInfo: nil) }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func matchesTheSelectedConfiguredInitializerOnlyAtTheThrowSite() throws {
            let config = try #require(makeConfig([
                "severity": "error",
                "generic_factory_usrs": ["c:objc(cs)NSError(im)initWithDomain:code:userInfo:"],
            ], "undifferentiated_thrown_error"))
            let source = #"""
                import Foundation
                func make() -> NSError { NSError(domain: "com.example.app", code: 7) }
                func read(_ original: NSError) throws {
                    guard original.code == 0 else { throw original }
                    if original.domain.isEmpty { throw make() }
                    if original.code == 7 { throw URLError(.unknown) }
                    throw NSError(domain: "com.example.app", code: 7)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line) == [7])
            #expect(results.contains { $0.reason.contains("configured generic factory") })
        }

        @Test
        func rejectsBareNamesInTheUSRList() {
            #expect(makeConfig(["generic_factory_usrs": ["fail"]], "undifferentiated_thrown_error") == nil)
        }
    #endif
}
