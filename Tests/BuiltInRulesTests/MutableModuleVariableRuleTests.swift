@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MutableModuleVariableRuleTests {
    @Test
    func reportsEachFileScopeStoredBinding() {
        let source = """
        var first = 1, second = 2
        var (left, (_, right)) = (1, (2, 3))
        var observed = 0 { willSet {} didSet {} }
        #if DEBUG
        var debug = 0
        #if os(macOS)
        var nested = 0
        #endif
        #else
        var release = 0
        #endif
        """
        let result = MutableModuleVariableRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [1, 1, 2, 2, 3, 5, 7, 10])
    }

    @Test(arguments: [
        "let value = 1",
        "var computed: Int { 1 }",
        "var computed: Int { get { 1 } set {} }",
        "struct S { static var value = 0; var member = 0 }",
        "func f() { var local = 0; local += 1 }",
        "if true { var local = 0; local += 1 }",
        "let f = { var local = 0; return local }",
        "#if DEBUG\nstruct S {\n#if os(macOS)\nstatic var member = 0\n#endif\n}\n#endif",
    ])
    func skipsOtherDeclarations(source: String) {
        #expect(MutableModuleVariableRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func actorIsolationDoesNotRemoveArchitectureFinding() {
        let source = "@MainActor var isolated = 0\nnonisolated(unsafe) var unlocked = 0"
        let result = MutableModuleVariableRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [1, 2])
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "var shared = 0")
        let rule = try MutableModuleVariableRule(configuration: ["severity": "error"])
        #expect(MutableModuleVariableRule().validate(file: file).first?.severity == .warning)
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: MutableModuleVariableRule.identifier)) {
            try MutableModuleVariableRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        var first = 0
        // swiftlint:disable mutable_module_variable
        var second = 0
        // swiftlint:enable mutable_module_variable
        var third = 0
        """
        let config = try #require(makeConfig(nil, MutableModuleVariableRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
