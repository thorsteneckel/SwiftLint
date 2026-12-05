@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ManualVersionComponentsRuleTests {
    @Test
    func checksIntegerPipelinesOnlyOnKnownVersions() throws {
        let config = try #require(makeConfig(nil, ManualVersionComponentsRule.identifier))
        let example = Example(code: """
            import Foundation
            let version = ProcessInfo.processInfo.operatingSystemVersionString
            let _ = version.split(separator: ".").compactMap { Int($0) }
            let _ = version.components(separatedBy: ".").compactMap(Int.init)
            let _ = version.split(separator: ".").map { Int($0) ?? 0 }
            let _ = version.split(separator: "-").compactMap { Int($0) }
            let _ = "build.4".split(separator: ".").compactMap { Int($0) }
            let _ = version.split(separator: ".").map { (piece: Substring) in piece.count }
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [3, 4, 5])
    }
}
