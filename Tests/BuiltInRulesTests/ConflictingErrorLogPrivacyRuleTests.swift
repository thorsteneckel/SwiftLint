#if os(macOS)
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConflictingErrorLogPrivacyRuleTests {
    @Test
    func detectsThePublicFieldBesideTheHashedErrorDescription() throws {
        let config = try #require(makeConfig(nil, ConflictingErrorLogPrivacyRule.identifier))
        let file = Example(code: #"""
            import Foundation
            import OSLog
            func attempt(_ logger: Logger, _ work: () throws -> Void) -> Bool {
                do { try work(); return true } catch let failure {
                    let reason = failure.localizedDescription
                    logger.fault("Reason: \(reason, privacy: .private(mask: .hash)), copy: \(reason, privacy: .public)")
                    return false
                }
            }
            """#)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
#endif
