#if os(macOS)
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FoundationArrayEnumerationRuleTests {
    @Test
    func findsAnImmutableAliasBehindAReverseEnumerator() throws {
        let config = try #require(makeConfig(nil, MutableFoundationArrayEnumerationRule.identifier))
        let file = Example(code: """
            import Foundation
            func removeStrings(_ array: NSMutableArray) {
                let destination = array
                for item in array.reverseObjectEnumerator() where item is String {
                    destination.remove(item)
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
#endif
