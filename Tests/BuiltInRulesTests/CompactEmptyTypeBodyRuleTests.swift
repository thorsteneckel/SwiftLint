@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CompactEmptyTypeBodyRuleTests {
    @Test
    func checksEachSupportedMemberBlockKind() {
        let source = """
        class A {
        }
        struct S {
        }
        enum E {
        }
        actor Worker {
        }
        protocol P {
        }
        extension S {
        }
        """
        let violations = CompactEmptyTypeBodyRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 3, 5, 7, 9, 11])
    }

    @Test(arguments: [
        "class A {}",
        "struct S { }",
        "enum E { case value }",
        "class A {\n// Intentional marker\n}",
        "class A {\n/* Intentional marker */\n}",
        "class A {\n#if DEBUG\nfunc work() {}\n#endif\n}",
        "@Example class A {\n}",
        "#example { class A {\n} }",
        "func work() {\n}",
        "class A {\n",
    ])
    func preservesCommentsMembersAttributesAndOtherBlocks(source: String) {
        #expect(CompactEmptyTypeBodyRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func nestedTypesAndConditionalBranchesAreChecked() {
        let source = """
        struct Outer {
            class Inner {
            }
        }
        #if DEBUG
        struct A {
        }
        #else
        struct B {
        }
        #endif
        """
        let violations = CompactEmptyTypeBodyRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 6, 9])
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "class A {\n}")
        let errorRule = try CompactEmptyTypeBodyRule(configuration: ["severity": "error"])
        #expect(CompactEmptyTypeBodyRule().validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: CompactEmptyTypeBodyRule.identifier)) {
            try CompactEmptyTypeBodyRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsUTF16Column() {
        let source = "let emoji = \"😀\"; class A {\n}"
        let violations = CompactEmptyTypeBodyRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.character == 27)
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        struct First {
        }
        // swiftlint:disable compact_empty_type_body
        struct Ignored {
        }
        // swiftlint:enable compact_empty_type_body
        struct Last {
        }
        """
        let config = try #require(makeConfig(nil, CompactEmptyTypeBodyRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 7])
    }
}
