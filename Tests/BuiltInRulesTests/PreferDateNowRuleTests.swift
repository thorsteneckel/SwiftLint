@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PreferDateNowRuleTests {
    @Test
    func checksOnlyCurrentTimeInitializers() throws {
        let config = try #require(makeConfig(nil, PreferDateNowRule.identifier))
        let source = Example(code: """
            import Foundation
            let first = Date()
            let other = Foundation.Date.init()
            let inferred: Date = .init()
            let fixed = Date(timeIntervalSince1970: 0)
            func injected(clock: () -> Date) -> Date { clock() }
            """)
        #expect(violations(source, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [2, 3, 4])
    }

    @Test
    func skipsALocallyDefinedProperty() throws {
        let config = try #require(makeConfig(nil, PreferDateNowRule.identifier))
        let source = Example(code: """
            import Foundation
            extension Date { static var now: Date { Date(timeIntervalSince1970: 0) } }
            let creation = Date()
            """)
        #expect(violations(source, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
