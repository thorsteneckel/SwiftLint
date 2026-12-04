import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .sourceKitRequestsWithoutRule)
struct FixedPositionVersionCheckRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyFixedPositionsUsedAsVersionComponents() throws {
        let code = Example(code: """
            import Foundation
            func check(_ title: String, _ amount: Int) {
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
                let prefix = version.prefix(1)
                _ = prefix == "1"
                _ = version.dropFirst(2).first == "7"
                _ = Int(version.prefix(3))
                _ = version[version.index(version.startIndex, offsetBy: 2)] == "7"
                _ = version.first?.wholeNumberValue
                print(version.prefix(12))
                _ = title.prefix(1) == "1"
                _ = version.prefix(amount) == "12"
            }
            """)
        let config = try #require(makeConfig(nil, FixedPositionVersionCheckRule.identifier))
        let findings = violations(code, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 6, 7, 8, 9])
    }
}
