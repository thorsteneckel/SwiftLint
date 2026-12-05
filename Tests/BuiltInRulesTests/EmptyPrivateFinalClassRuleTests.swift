@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyPrivateFinalClassRuleTests {
    @Test(arguments: [
        "private final class Marker {}",
        "final private class Marker { }",
        "private final class Marker {\t}",
        "private final class Marker {}; let instance = Marker()",
        "private final class Marker {}\nextension Marker { func work() {} }",
    ])
    func reportsSelectedWrittenForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(EmptyPrivateFinalClassRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "private final class Marker {\n}",
        "private class Marker {}",
        "final class Marker {}",
        "fileprivate final class Marker {}",
        "private final class Marker: Base {}",
        "private final class Marker: Protocol {}",
        "private final class Marker<T> {}",
        "@Example private final class Marker {}",
        "private final class Marker { /* intentional */ }",
        "private /* intentional */ final class Marker {}",
        "private final class Marker { func work() {} }",
        "struct Outer { private final class Marker {} }",
        "func f() { final class Marker {} }",
        "#if DEBUG\nprivate final class Marker {}\n#endif",
        "#example({ private final class Marker {} })",
        "let text = \"private final class Marker {}\"",
    ])
    func ignoresOtherOrAmbiguousForms(source: String) {
        #expect(EmptyPrivateFinalClassRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func adjacentCommentsDoNotSuppressTheDeclaration() {
        let source = "// Marker role may be intentional.\nprivate final class Marker {} // Kept for review."
        let result = EmptyPrivateFinalClassRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test
    func skipsMalformedDeclaration() {
        let file = SwiftLintFile(contents: "private final class Marker {")
        #expect(file.syntaxTree.hasError)
        #expect(EmptyPrivateFinalClassRule().validate(file: file).isEmpty)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; private final class Marker {}\r\n"
        let result = EmptyPrivateFinalClassRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 33)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try EmptyPrivateFinalClassRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "private final class Marker {}")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: EmptyPrivateFinalClassRule.identifier)) {
            try EmptyPrivateFinalClassRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        private final class First {}
        // swiftlint:disable empty_private_final_class
        private final class Disabled {}
        // swiftlint:enable empty_private_final_class
        private final class Last {}
        """
        let config = try #require(makeConfig(nil, EmptyPrivateFinalClassRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
