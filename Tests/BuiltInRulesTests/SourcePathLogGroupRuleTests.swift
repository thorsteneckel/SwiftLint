@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SourcePathLogGroupRuleTests {
    #if canImport(OSLog)
    @Test
    func checksOnlyLabelsThatContainTheCheckoutPath() throws {
        let config = try #require(makeConfig(nil, SourcePathLogGroupRule.identifier))
        let example = Example(code: #"""
            import Foundation
            import OSLog
            func configure() {
                let path = #filePath
                _ = Logger(subsystem: path, category: "network")
                _ = OSLog(subsystem: "com.example", category: "source:\(path)")
                _ = Logger(subsystem: "prefix." + path, category: #fileID)
                _ = Logger(subsystem: "com.example", category: URL(fileURLWithPath: path).lastPathComponent)
                let logger = Logger(subsystem: "com.example", category: "network")
                logger.debug("source: \(path)")
            }
            """#)
        let results = violations(example, config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line) == [5, 6, 7])
    }
    #endif

    @Test
    func excludesUnrelatedInitializers() throws {
        let config = try #require(makeConfig(nil, SourcePathLogGroupRule.identifier))
        let example = Example(code: """
            struct Local { init(subsystem: String, category: String) {} }
            let logger = Local(subsystem: #filePath, category: #filePath)
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
