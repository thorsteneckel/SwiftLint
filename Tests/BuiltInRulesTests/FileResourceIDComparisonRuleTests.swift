import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FileResourceIDComparisonRuleTests {
    #if os(macOS)
        @Test
        func distinguishesReferenceIdentityFromUnavailableValueEquality() throws {
            let config = try #require(makeConfig(["severity": "error"], "file_resource_identifier_comparison"))
            let source = #"""
                import Foundation
                func checked(_ a: URL, _ b: URL) -> Bool {
                    let one = try? a.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
                    let two = (try? b.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier
                    return one === two
                }
                func optional(_ a: URLResourceValues, _ b: URLResourceValues) -> Bool {
                    let one = a.fileResourceIdentifier as? NSObject
                    let two = b.fileResourceIdentifier as? NSObject
                    return one == two
                }
                func unwrapped(_ a: URLResourceValues, _ b: URLResourceValues) -> Bool? {
                    guard let left = a.fileResourceIdentifier, let right = b.fileResourceIdentifier else { return nil }
                    return left !== right
                }
                func unequal(_ a: URLResourceValues, _ b: URLResourceValues) -> Bool {
                    return (a.fileResourceIdentifier as? NSObject) != (b.fileResourceIdentifier as? NSObject)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [5, 10, 14, 17])
            #expect(results.allSatisfy { $0.severity == .error })
            #expect(results.contains { $0.reason.contains("isEqual") })
            #expect(results.contains { $0.reason.contains("before comparing") })
        }

        @Test
        func preservesValueComparisonsWithKnownPresenceAndUnrelatedKindsOfIdentity() throws {
            let config = try #require(makeConfig(nil, "file_resource_identifier_comparison"))
            let source = #"""
                import Foundation
                func equal(_ a: URLResourceValues, _ b: URLResourceValues) -> Bool? {
                    guard let one = a.fileResourceIdentifier, let two = b.fileResourceIdentifier else { return nil }
                    return one.isEqual(two)
                }
                func guarded(_ a: URLResourceValues, _ b: URLResourceValues) -> Bool? {
                    let one = a.fileResourceIdentifier as? NSObject
                    let two = b.fileResourceIdentifier as? NSObject
                    guard one != nil && two != nil else { return nil }
                    return one == two
                }
                func path(_ a: URL, _ b: URL) -> Bool { a.path == b.path }
                func volume(_ a: URLResourceValues, _ b: URLResourceValues) -> Bool {
                    (a.volumeIdentifier as? NSObject) === (b.volumeIdentifier as? NSObject)
                }
                class Entry { let fileResourceIdentifier: NSObject? = nil }
                func custom(_ a: Entry, _ b: Entry) -> Bool { a.fileResourceIdentifier === b.fileResourceIdentifier }
                func mixed(_ a: URLResourceValues, _ other: NSObject) -> Bool { a.fileResourceIdentifier === other }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func preservesExplicitNonmissingPreconditionsAndIntentionalUnknownChecks() throws {
            let config = try #require(makeConfig(nil, "file_resource_identifier_comparison"))
            let source = #"""
                import Foundation
                func known(_ a: URLResourceValues, _ b: URLResourceValues) -> Bool {
                    let one = a.fileResourceIdentifier as? NSObject
                    let two = b.fileResourceIdentifier as? NSObject
                    precondition(one != nil)
                    return one == two
                }
                func missing(_ a: URLResourceValues, _ b: URLResourceValues) -> Bool {
                    a.fileResourceIdentifier == nil && b.fileResourceIdentifier == nil
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
