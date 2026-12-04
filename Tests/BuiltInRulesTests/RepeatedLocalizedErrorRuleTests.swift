import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RepeatedLocalizedErrorRuleTests {
    #if os(macOS)
        @Test
        func findsIndependentLocalizationsOfOneStableError() throws {
            let config = try #require(makeConfig(["severity": "error"], "repeated_localized_error"))
            let source = #"""
                import Foundation
                let domain = "com.example.reader"
                let code = 0x10
                func load() throws {
                    throw NSError(domain: domain, code: code, userInfo: [
                        NSLocalizedDescriptionKey: NSLocalizedString("missing", tableName: "Errors", comment: "Alert"),
                    ])
                }
                func open() throws {
                    throw Foundation.NSError(domain: "com.example.reader", code: 16, userInfo: [
                        Foundation.NSLocalizedDescriptionKey:
                            NSLocalizedString("missing", tableName: "Errors", comment: "Alert"),
                    ])
                }
                func save() throws {
                    let text = String(localized: "write", table: "Alerts", bundle: .main, comment: "Alert")
                    throw NSError(domain: domain, code: -2, userInfo: [NSLocalizedDescriptionKey: text])
                }
                func retry() throws {
                    let text = String(localized: "write", table: "Alerts", bundle: .main, comment: "Alert")
                    throw NSError(domain: domain, code: -2, userInfo: [NSLocalizedDescriptionKey: text])
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [10, 21])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func preservesDynamicServerMessagesAndInconsistentPresentation() throws {
            let config = try #require(makeConfig(["severity": "error"], "repeated_localized_error"))
            let source = #"""
                import Foundation
                let domain = "com.example.reader"
                func first() throws {
                    throw NSError(domain: domain, code: 2, userInfo: [
                        NSLocalizedDescriptionKey: String(localized: "open"),
                    ])
                }
                func second() throws {
                    throw NSError(domain: domain, code: 2, userInfo: [
                        NSLocalizedDescriptionKey: String(localized: "open"),
                    ])
                }
                func server(_ remote: String) throws {
                    throw NSError(domain: domain, code: 2, userInfo: [NSLocalizedDescriptionKey: remote])
                }
                func table1() throws {
                    throw NSError(domain: domain, code: 3, userInfo: [
                        NSLocalizedDescriptionKey: NSLocalizedString("open", tableName: "First", comment: ""),
                    ])
                }
                func table2() throws {
                    throw NSError(domain: domain, code: 3, userInfo: [
                        NSLocalizedDescriptionKey: NSLocalizedString("open", tableName: "Second", comment: ""),
                    ])
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func keepsCentralizedMessagesAndAdditionalErrorDetails() throws {
            let config = try #require(makeConfig(["severity": "error"], "repeated_localized_error"))
            let source = #"""
                import Foundation
                let msg = NSLocalizedString("show", comment: "An alert")
                func one() throws {
                    throw NSError(domain: "com.example.app", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
                }
                func two() throws {
                    throw NSError(domain: "com.example.app", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
                }
                func presentation() throws {
                    throw NSError(domain: "com.example.app", code: 5, userInfo: [
                        NSLocalizedDescriptionKey: String(localized: "check"),
                    ])
                }
                func repeated() throws {
                    throw NSError(domain: "com.example.app", code: 5, userInfo: [
                        NSLocalizedDescriptionKey: String(localized: "check"),
                    ])
                }
                func causal(_ underlying: NSError) throws {
                    throw NSError(domain: "com.example.app", code: 5, userInfo: [
                        NSLocalizedDescriptionKey: String(localized: "check"), NSUnderlyingErrorKey: underlying,
                    ])
                }
                enum Failure: Error {
                    func technical(_ cause: NSError) throws {
                        throw NSError(domain: "com.example.app", code: 4, userInfo: [
                            NSLocalizedDescriptionKey: String(localized: "failed"), NSUnderlyingErrorKey: cause,
                        ])
                    }
                    func expected() throws {
                        throw NSError(domain: "com.example.app", code: 4, userInfo: [
                            NSLocalizedDescriptionKey: String(localized: "failed"),
                        ])
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func ignoresUserDefinedLookalikesSystemDomainsAndTechnicalText() throws {
            let config = try #require(makeConfig(["severity": "error"], "repeated_localized_error"))
            let source = #"""
                import Foundation
                struct Fake: Error { init(domain: String, code: Int, userInfo: [String: String]) {} }
                func a() throws {
                    throw Fake(domain: "com.example.app", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: String(localized: "a"),
                    ])
                }
                func b() throws {
                    throw Fake(domain: "com.example.app", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: String(localized: "a"),
                    ])
                }
                func c() throws {
                    throw NSError(domain: NSCocoaErrorDomain, code: 1, userInfo: [NSDebugDescriptionErrorKey: "debug"])
                }
                func d() throws {
                    throw NSError(domain: NSCocoaErrorDomain, code: 1, userInfo: [NSDebugDescriptionErrorKey: "debug"])
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
