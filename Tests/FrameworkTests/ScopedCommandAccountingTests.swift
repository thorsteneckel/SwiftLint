import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ScopedCommandAccountingTests {
    private func lint(_ code: String, superfluous: Bool = false) throws -> [StyleViolation] {
        let config = try #require(makeConfig(nil, "colon", skipDisableCommandTests: !superfluous))
        return violations(Example(code: code), config: config)
    }

    @Test
    func superfluousCommandsDoNotSplitLongerDisable() throws {
        let code = """
            // swiftlint:disable colon
            // swiftlint:disable:this colon
            let first:String = ""
            // swiftlint:enable colon
            """
        #expect(try lint(code, superfluous: true).isEmpty)
    }

    @Test(arguments: [
        """
        // swiftlint:disable colon
        // swiftlint:enable:next colon
        let visible:String = ""
        let suppressed:String = ""
        // swiftlint:enable colon
        """,
        """
        // swiftlint:disable colon
        let suppressed:String = ""
        // swiftlint:enable:next colon
        let visible:String = ""
        // swiftlint:enable colon
        """,
    ])
    func temporaryEnableDoesNotSplitSuperfluousAccounting(code: String) throws {
        let result = try lint(code, superfluous: true)
        #expect(result.map(\.ruleIdentifier) == ["colon"])
    }

    @Test
    func enabledViolationDoesNotMakeDisableUseful() throws {
        let code = """
            // swiftlint:disable colon
            // swiftlint:enable:next colon
            let visible:String = ""
            // swiftlint:enable colon
            """
        let identifiers = try lint(code, superfluous: true).map(\.ruleIdentifier)
        #expect(identifiers.filter { $0 == "colon" }.count == 1)
        #expect(identifiers.filter { $0 == "superfluous_disable_command" }.count == 1)
    }

    @Test
    func scopedDisableSuperfluousDetectionUsesRawViolations() throws {
        let useful = """
            // swiftlint:disable:next colon
            let first:String = ""
            """
        let unused = """
            // swiftlint:disable:next colon
            let first = 0
            """
        #expect(try lint(useful, superfluous: true).isEmpty)
        #expect(try lint(unused, superfluous: true).map(\.ruleIdentifier) == ["superfluous_disable_command"])
    }

    @Test
    func disableAllContinuesToSuppressSuperfluousCommands() throws {
        let code = """
            // swiftlint:disable all
            // swiftlint:disable:next colon
            let first = 0
            // swiftlint:enable all
            """
        #expect(try lint(code, superfluous: true).isEmpty)
    }

    @Test(arguments: ["", "// swiftlint:disable:previous nesting\n"])
    func blanketDisableAllDoesNotDependOnLaterPreviousCommand(nextCommand: String) throws {
        let code = "// swiftlint:disable all\n\(nextCommand)print(123)\n"
        let config = try #require(makeConfig(nil, "blanket_disable_command", skipDisableCommandTests: true))
        let result = violations(Example(code: code), config: config)
        #expect(result.map(\.ruleIdentifier) == ["blanket_disable_command"])
    }

    @Test(arguments: ["\n", "\r\n"])
    func blanketDisablePositionRemainsAtWrittenCommand(newline: String) throws {
        let directive = "// 😀 swiftlint:disable all"
        let code = [directive, "// swiftlint:disable:previous nesting", "print(123)"].joined(separator: newline)
        let config = try #require(makeConfig(nil, "blanket_disable_command", skipDisableCommandTests: true))
        let result = violations(Example(code: code), config: config)
        #expect(result.map(\.ruleIdentifier) == ["blanket_disable_command"])
        #expect(result.first?.location.line == 1)
        #expect(result.first?.location.character == directive.utf16.count - 2)
    }

    @Test
    func laterSuppressedPreviousCommandDoesNotHideEarlierNextCommand() throws {
        let code = """
            // swiftlint:disable:next nesting
            // swiftlint:disable all
            // swiftlint:disable:previous nesting
            print(123)
            // swiftlint:enable all
            """
        let config = try #require(makeConfig(nil, "nesting"))
        let result = violations(Example(code: code), config: config)
        #expect(result.map(\.ruleIdentifier) == ["superfluous_disable_command"])
        #expect(result.first?.location.line == 2)
    }

    @Test
    func unknownScopedRuleIsStillReported() throws {
        let code = """
            // swiftlint:disable:next not_a_swiftlint_rule
            let first = 0
            """
        #expect(try lint(code, superfluous: true).map(\.ruleIdentifier) == ["superfluous_disable_command"])
    }

    @Test(arguments: ["all", "superfluous_disable_command"])
    func maskedScopedUnknownDoesNotLeakIntoFollowingLine(mask: String) throws {
        let code = """
            // swiftlint:disable typo
            // swiftlint:disable:next \(mask) typo
            let x = 0
            """
        let unknown = try lint(code, superfluous: true).filter { $0.reason.contains("typo") }
        #expect(unknown.compactMap(\.location.line) == [1])
    }

    @Test(arguments: [("previous", 1), ("next", 3)])
    func unmaskedScopedUnknownIsReportedOnTargetLine(modifier: String, line: Int) throws {
        let code = """
            let first = 0
            // swiftlint:disable:\(modifier) typo
            let last = 0
            """
        let unknown = try lint(code, superfluous: true).filter { $0.reason.contains("typo") }
        #expect(unknown.compactMap(\.location.line) == [line])
    }

    @Test(arguments: ["all", "superfluous_disable_command"])
    func unknownPreviousCommandRespectsSuppressionAtItsWrittenPosition(mask: String) throws {
        let code = """
            // swiftlint:disable \(mask)
            // swiftlint:disable:previous typo
            // swiftlint:enable \(mask)
            """
        let unknown = try lint(code, superfluous: true).filter { $0.reason.contains("typo") }
        #expect(unknown.isEmpty)
    }

    @Test
    func unknownRuleIsReportedOnceWhenAnotherRuleHasScopedDisable() throws {
        let code = """
            // swiftlint:disable not_a_swiftlint_rule
            // swiftlint:disable:next colon
            let first = 0
            // swiftlint:enable not_a_swiftlint_rule
            """
        let unknown = try lint(code, superfluous: true).filter {
            $0.ruleIdentifier == "superfluous_disable_command" && $0.reason.contains("not_a_swiftlint_rule")
        }
        #expect(unknown.compactMap(\.location.line) == [1])
    }

    @Test
    func separateUnknownDisableCommandsAreReportedSeparately() throws {
        let code = """
            // swiftlint:disable not_a_swiftlint_rule
            // swiftlint:enable not_a_swiftlint_rule
            // swiftlint:disable not_a_swiftlint_rule
            // swiftlint:enable not_a_swiftlint_rule
            """
        #expect(try lint(code, superfluous: true).compactMap(\.location.line) == [1, 3])
    }

    @Test(arguments: [
        "// swiftlint:enable:next not_a_swiftlint_rule",
        "// swiftlint:disable:next all",
        "// swiftlint:disable:next superfluous_disable_command",
    ])
    func unknownRuleIsReportedAfterTemporarySuppression(command: String) throws {
        let code = """
            \(command)
            // swiftlint:disable not_a_swiftlint_rule
            let first = 0
            // swiftlint:enable not_a_swiftlint_rule
            """
        let unknown = try lint(code, superfluous: true).filter { $0.reason.contains("not_a_swiftlint_rule") }
        #expect(unknown.compactMap(\.location.line) == [3])
        #expect(unknown.first?.location.character == nil)
    }

    @Test(arguments: [("previous", 0), ("next", 2)])
    func unknownScopedRuleOutsideFileRetainsTargetLine(modifier: String, line: Int) throws {
        let code = "// swiftlint:disable:\(modifier) not_a_swiftlint_rule"
        let unknown = try lint(code, superfluous: true).filter { $0.reason.contains("not_a_swiftlint_rule") }
        #expect(unknown.compactMap(\.location.line) == [line])
    }

    @Test(arguments: ["all", "superfluous_disable_command"])
    func unknownRuleRespectsSuppression(identifier: String) throws {
        let code = """
            // swiftlint:disable \(identifier)
            // swiftlint:disable not_a_swiftlint_rule
            // swiftlint:enable not_a_swiftlint_rule
            // swiftlint:enable \(identifier)
            """
        #expect(try lint(code, superfluous: true).isEmpty)
    }
}
