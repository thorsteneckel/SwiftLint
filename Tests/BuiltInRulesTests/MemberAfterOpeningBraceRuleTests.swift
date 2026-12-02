@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MemberAfterOpeningBraceRuleTests {
    @Test
    func severityConfigurationIsRespected() throws {
        let file = SwiftLintFile(contents: "struct S { let value = 0\n}")
        let defaultRule = MemberAfterOpeningBraceRule()
        let warningRule = try MemberAfterOpeningBraceRule(configuration: ["severity": "warning"])
        let errorRule = try MemberAfterOpeningBraceRule(configuration: ["severity": "error"])

        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(warningRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: MemberAfterOpeningBraceRule.identifier)) {
            try MemberAfterOpeningBraceRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; struct S { let value = 0\n}"
        let violations = MemberAfterOpeningBraceRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 30)
    }

    @Test
    func nestedBodiesAreCheckedIndependently() {
        let source = "struct Outer { struct Inner { let value = 0\n    }\n}"
        let violations = MemberAfterOpeningBraceRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [1, 1])
        #expect(violations.map(\.location.character) == [16, 31])
    }

    @Test(arguments: [
        ("#sourceLocation(file: \"virtual.swift\", line: 200)\nstruct S { let value = 0\n}\n#sourceLocation()", 2, 12),
        ("struct S { let value = 0\n#sourceLocation(file: \"virtual.swift\", line: 200)\n}\n#sourceLocation()", 1, 12),
    ])
    func sourceLocationDirectivesDoNotChangePhysicalLocations(source: String, line: Int, column: Int) {
        let violations = MemberAfterOpeningBraceRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == line)
        #expect(violations.first?.location.character == column)
    }

    @Test(arguments: [
        "struct S { #if FLAG\nlet value = 0\n#endif\n}",
        "struct S { #sourceLocation(file: \"generated.swift\", line: 42)\nlet value = 0\n}",
        "struct S { #warning(\"note\")\nlet value = 0\n}",
        "struct S { #error(\"stop\")\nlet value = 0\n}",
        "struct S { #example()\n}",
        "struct S { let value = 0",
    ])
    func skipsDirectivesMacrosAndIncompleteBodies(source: String) {
        let violations = MemberAfterOpeningBraceRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.isEmpty)
    }
}
