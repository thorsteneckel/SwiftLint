import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LexicographicVersionComparisonTests {
    @Test
    func usesVersionOriginsAndSkipsArbitraryIdentifiers() throws {
        let config = try #require(makeConfig(nil, LexicographicVersionComparisonRule.identifier))
        let example = Example(code: """
            import Foundation
            let key = "CFBundleShortVersionString"
            let version = Bundle.main.object(forInfoDictionaryKey: key) as! String
            let alias = version
            let _ = alias < "10.0"
            let _ = "9.10" >= alias
            let _ = alias == "1.0"
            let _ = alias < "build-10"
            let _ = "9.10" < "10.0"
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as! String
            let _ = build > "9.10"
            let bundle = (Bundle.main.infoDictionary?[key] as? String)!
            let _ = bundle <= "10.0.0"
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [5, 6, 13])
    }

    @Test
    func componentsReverseTheLexicographicOrdering() {
        #expect("9.10" > "10.0")
        #expect([9, 10].lexicographicallyPrecedes([10, 0]))
    }
}
