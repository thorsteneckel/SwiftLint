@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ObjectIdentifierTableKeyRuleTests {
    @Test
    func ignoresAnIdentifierTableWithDifferentInsertionSemantics() throws {
        let config = try #require(makeConfig(nil, ObjectIdentifierTableKeyRule.identifier))
        let file = Example(code: """
            extension Set where Element == ObjectIdentifier {
                mutating func insert(_ value: Element) {}
            }
            final class Item {}
            func unique(_ items: [Item]) -> Int {
                var seen: Set<UnsafeMutableRawPointer> = []
                for item in items { seen.insert(Unmanaged.passUnretained(item).toOpaque()) }
                return seen.count
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
