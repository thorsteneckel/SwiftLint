#if canImport(Darwin)
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NetworkArchiveClassListRuleTests {
    @Test
    func distinguishesDownloadedAndLocalArchives() throws {
        let config = try #require(makeConfig(nil, NetworkArchiveClassListRule.identifier))
        let file = Example(code: """
            import Foundation
            func read(_ local: URL) throws {
                let remote = URL(string: "https://example.invalid/fixture")!
                let online = try Data(contentsOf: remote)
                let offline = try Data(contentsOf: local)
                _ = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSString.self, NSObject.self], from: online)
                _ = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSString.self, NSObject.self], from: offline)
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
#endif
