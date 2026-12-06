import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnderlyingErrorKeyLiteralRuleTests {
    @Test(arguments: [
        (#""context": "Store""#, 1),
        ("NSUnderlyingErrorKey: cause", 0),
    ])
    func preservesAnExistingCause(additionalEntry: String, expectedCount: Int) throws {
        let config = try #require(makeConfig(nil, UnderlyingErrorKeyLiteralRule.identifier))
        let file = Example(code: """
            import Foundation
            func work() throws {}
            public func load() throws {
                do { try work() } catch let cause {
                    throw NSError(domain: "Store", code: 4, userInfo: [
                        "NSUnderlyingErrorKey": cause as NSError, \(additionalEntry),
                    ])
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == expectedCount)
    }

    @Test(.enabled(if: !Request.disableSourceKit), .temporaryDirectory, .sourceKitRequestsWithoutRule)
    func checksMissingCausesOnlyInSelectedFunctions() throws {
        let path = URL.cwd.appending(path: "CauseBoundary.swift")
        let source = Self.source
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let arguments = ["-module-name", "App", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        func usr(_ name: String) throws -> String {
            let range = try #require(source.range(of: "func " + name))
            let index = try #require(range.lowerBound.samePosition(in: source.utf8))
            let offset = source.utf8.distance(from: source.utf8.startIndex, to: index) + 5
            let request = Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: ByteCount(offset),
                                                               arguments: arguments)
            let info = try request.sendIfNotDisabled()
            return try #require(info["key.usr"] as? String)
        }
        let rule = try UnderlyingErrorKeyLiteralRule(configuration: [
            "cause_preserving_function_usrs": [try usr("selected"), try usr("lookalike")],
        ])
        let results = rule.validate(file: file, compilerArguments: arguments)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6, 8, 14])
        let defaults = UnderlyingErrorKeyLiteralRule().validate(file: file, compilerArguments: arguments)
        #expect(defaults.compactMap(\.location.line) == [14])
        #expect(throws: Issue.invalidConfiguration(ruleID: UnderlyingErrorKeyLiteralRule.identifier)) {
            try UnderlyingErrorKeyLiteralRule(configuration: ["cause_preserving_function_usrs": ["selected"]])
        }
    }

    private static let source = """
        import Foundation
        func work() throws {}
        func selected() throws {
            do { try work() } catch { throw NSError(domain: "app", code: 1) }
            do { try work() } catch { throw NSError(domain: "app", code: 1, userInfo: nil) }
            do { try work() } catch { throw NSError(domain: "app", code: 1, userInfo: [:]) }
            do { try work() } catch {
                throw NSError(domain: "app", code: 1, userInfo: [NSLocalizedDescriptionKey: "failed"])
            }
            do { try work() } catch {
                throw NSError(domain: "app", code: 1, userInfo: [NSUnderlyingErrorKey: error])
            }
            do { try work() } catch {
                throw NSError(domain: "app", code: 1, userInfo: ["NSUnderlyingErrorKey": error])
            }
            do { try work() } catch {
                throw NSError(domain: "app", code: 1, userInfo: ["unknown": error])
            }
            do { try work() } catch { throw error }
        }
        func privateBoundary() throws {
            do { try work() } catch { throw NSError(domain: "app", code: 1) }
        }
        struct Scope {
            struct NSError: Error {
                init(domain: String, code: Int, userInfo: [String: Any]? = nil) {}
            }
            func lookalike() throws {
                do { try work() } catch { throw NSError(domain: "app", code: 1) }
            }
        }
        """
}
