import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)  // swiftlint:disable:next type_name
struct ResolvedPackageEvidenceRuleRegisteredReasonTests {
    @Test
    func constructsRegisteredFinding() throws {
        let registered = try #require(RuleRegistry.shared.rule(forID: ResolvedPackageEvidenceRule.identifier))
        let file = SwiftLintFile(contents: "")
        let violation = StyleViolation(
            ruleDescription: registered.description,
            location: Location(file: file, byteOffset: ByteCount(0)))
        #expect(!violation.reason.hasSuffix("."))
    }
}
