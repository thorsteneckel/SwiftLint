@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConditionalImportSpacingRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsNoBlankLineAfterSimpleImportBlock(lineBreak: String) {
        let source = ["#if FIRST", "import First", "#else", "import Second", "#endif", "struct S {}"]
            .joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BlankLineAfterConditionalImportsRule().validate(file: file)
        #expect(result.count == 1)
        if lineBreak != "\r" {
            #expect(result.first?.location.line == 6)
        }
    }

    @Test(arguments: [
        "struct S {}",
        "class C {}",
        "actor A {}",
        "enum E {}",
        "protocol P {}",
        "extension S {}",
        "func f() {}",
    ])
    func supportsSelectedTopLevelDeclarations(declaration: String) {
        let source = "#if FIRST\nimport First\n#endif\n" + declaration
        #expect(BlankLineAfterConditionalImportsRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test(arguments: [
        "#if FIRST\nimport First\n#endif\n\nstruct S {}",
        "#if FIRST\nimport First\n#endif\n \t\nstruct S {}",
        "#if FIRST\nimport First\n#endif\nimport Second\nstruct S {}",
        "import First\n#if SECOND\nimport Second\n#endif\nstruct S {}",
        "#if FIRST\nimport First\n#endif\n#if SECOND\nimport Second\n#endif\nstruct S {}",
        "#if FIRST\nimport First\n#endif\n// explanation\nstruct S {}",
        "#if FIRST\n// explanation\nimport First\n#endif\nstruct S {}",
        "#if FIRST\nimport First\n#endif // explanation\nstruct S {}",
        "#if FIRST\n@testable import First\n#endif\nstruct S {}",
        "#if FIRST\nimport First\n#endif\n@MainActor struct S {}",
        "#if FIRST\n#if SECOND\nimport First\n#endif\n#endif\nstruct S {}",
        "#if FIRST\nlet value = 1\n#endif\nstruct S {}",
        "#if FIRST\n#endif\nstruct S {}",
        "#if FIRST\nimport First\n#endif",
        "#if FIRST\nimport First\n#endif\nlet value = 1",
        "",
    ])
    func ignoresOtherOrAmbiguousForms(source: String) {
        #expect(BlankLineAfterConditionalImportsRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["/// Documentation.", "/** Documentation. */"])
    func skipsDocumentationCommentsInTheGap(comment: String) {
        let source = "#if FIRST\nimport First\n#endif\n" + comment + "\nstruct S {}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(BlankLineAfterConditionalImportsRule().validate(file: file).isEmpty)
    }

    @Test
    func allowsShebangBeforeImportBlock() {
        let source = "#!/usr/bin/swift\n#if FIRST\nimport First\n#endif\nstruct S {}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BlankLineAfterConditionalImportsRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 5)
    }

    @Test
    func allowsEmptyConditionalBranchesWhenAnotherContainsAnImport() {
        let source = "#if FIRST\nimport First\n#else\n#endif\nfunc f() {}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(BlankLineAfterConditionalImportsRule().validate(file: file).count == 1)
    }

    @Test
    func macroInFollowingDeclarationDoesNotChangeTheImportBoundary() {
        let source = "#if FIRST\nimport First\n#endif\nfunc f() { #example() }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(BlankLineAfterConditionalImportsRule().validate(file: file).count == 1)
    }

    @Test
    func ignoresSourceLocationDirectivesAnywhereInFile() {
        let source = "#if FIRST\nimport First\n#endif\nstruct S {}\n#sourceLocation(file: \"x\", line: 42)"
        #expect(BlankLineAfterConditionalImportsRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func allowsHeaderCommentsAndReportsCRLFPhysicalLocation() {
        let source = "// 😀 header\r\n#if FIRST\r\nimport First\r\n#endif\r\nstruct S {}\r\n"
        let result = BlankLineAfterConditionalImportsRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 5)
        #expect(result.first?.location.character == 1)
    }

    @Test
    func skipsMalformedFile() {
        let file = SwiftLintFile(contents: "#if FIRST\nimport First\n#endif\nstruct S {")
        #expect(file.syntaxTree.hasError)
        #expect(BlankLineAfterConditionalImportsRule().validate(file: file).isEmpty)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try BlankLineAfterConditionalImportsRule(configuration: ["severity": "error"])
        let source = "#if FIRST\nimport First\n#endif\nstruct S {}"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).first?.severity == .error)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let disabled = """
        // swiftlint:disable blank_line_after_conditional_imports
        #if FIRST
        import First
        #endif
        struct S {}
        """
        let reenabled = """
        // swiftlint:disable blank_line_after_conditional_imports
        // swiftlint:enable blank_line_after_conditional_imports
        #if FIRST
        import First
        #endif
        struct S {}
        """
        let config = try #require(makeConfig(nil, BlankLineAfterConditionalImportsRule.identifier,
                                             skipDisableCommandTests: true))
        #expect(violations(Example(code: disabled), config: config).isEmpty)
        #expect(violations(Example(code: reenabled), config: config).count == 1)
    }
}
