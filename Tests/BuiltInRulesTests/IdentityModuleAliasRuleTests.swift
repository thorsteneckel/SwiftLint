import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct IdentityModuleAliasRuleTests {
    private func makeFile(_ source: String, name: String = "Package.swift") throws -> SwiftLintFile {
        let url = URL.cwd.appending(path: name, directoryHint: .notDirectory)
        try source.write(to: url, atomically: true, encoding: .utf8)
        return try #require(SwiftLintFile(path: url, isTestFile: true))
    }

    @Test(.temporaryDirectory)
    func reportsMatchingEntriesAndSeverity() throws {
        let source = """
        import PackageDescription
        let dependency = Target.Dependency.product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"])
        """
        let file = try makeFile(source)
        let defaultRule = IdentityModuleAliasRule()
        let errorRule = try IdentityModuleAliasRule(configuration: ["severity": "error"])
        let violations = defaultRule.validate(file: file)
        #expect(violations.count == 1)
        #expect(violations.first?.severity == .warning)
        #expect(violations.first?.location.line == 2)
        #expect(violations.first?.location.character == 89)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: IdentityModuleAliasRule.identifier)) {
            try IdentityModuleAliasRule(configuration: ["severity": "invalid"])
        }
    }

    @Test(.temporaryDirectory)
    func skipsOtherFilenamesAndMissingImport() throws {
        let call = """
        let d = Target.Dependency.product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"])
        """
        let otherFile = try makeFile("import PackageDescription\n" + call, name: "Other.swift")
        let noImport = try makeFile(call)
        #expect(IdentityModuleAliasRule().validate(file: otherFile).isEmpty)
        #expect(IdentityModuleAliasRule().validate(file: noImport).isEmpty)
        #expect(IdentityModuleAliasRule().validate(file: SwiftLintFile(contents: "import PackageDescription\n" + call))
            .isEmpty)
    }

    @Test(.temporaryDirectory)
    func reportsEachMatchingLiteralEntry() throws {
        let source = """
        import PackageDescription
        let d = Target.Dependency.product(name: "Foo", package: "foo", moduleAliases: [
            "Foo": "Foo", "Bar": "Bar", "Old": "New",
        ])
        """
        let violations = IdentityModuleAliasRule().validate(file: try makeFile(source))
        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [3, 3])
    }

    @Test(.temporaryDirectory)
    func recognizesContextualProductsInTargetDependenciesAndTypedVariables() throws {
        let source = """
        import PackageDescription
        let first = Target.target(name: "First", dependencies: [
            .product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"]),
        ])
        let second = Package(name: "Example", targets: [
            .testTarget(name: "Tests", dependencies: [
                .product(name: "Bar", package: "bar", moduleAliases: ["Bar": "Bar"]),
            ]),
        ])
        let third: Target.Dependency = .product(name: "Baz", package: "baz", moduleAliases: ["Baz": "Baz"])
        let more: [Target.Dependency] = [
            .product(name: "Quux", package: "quux", moduleAliases: ["Quux": "Quux"]),
        ]
        let generic: Array<Target.Dependency> = [.product(name: "A", package: "a", moduleAliases: ["A": "A"])]
        let standard: Swift.Array<Target.Dependency> = [.product(name: "B", package: "b", moduleAliases: ["B": "B"])]
        """
        let violations = IdentityModuleAliasRule().validate(file: try makeFile(source))
        #expect(violations.map(\.location.line) == [3, 7, 10, 12, 14, 15])
    }

    @Test(.temporaryDirectory)
    func ignoresContextualProductsOutsideRecognizedDependencyContexts() throws {
        let source = """
        import PackageDescription
        let first = .product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"])
        let second = Other.target(name: "App", dependencies: [
            .product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"]),
        ])
        let third = Target.target(name: "App", other: [
            .product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"]),
        ])
        let fourth: Other.Dependency = .product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"])
        let fifth: [Other.Dependency] = [
            .product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"]),
        ]
        let sixth: Other.Array<Target.Dependency> = [
            .product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"]),
        ]
        """
        #expect(IdentityModuleAliasRule().validate(file: try makeFile(source)).isEmpty)
    }

    @Test(.temporaryDirectory, arguments: [
        "Target.Dependency.product(name: \"Foo\", package: \"foo\", moduleAliases: [\"Foo\": \"Bar\"])",
        "Target.Dependency.product(name: \"Foo\", package: \"foo\", moduleAliases: [\"Foo\": alias])",
        "Target.Dependency.product(name: \"Foo\", package: \"foo\", moduleAliases: aliases)",
        ".product(name: \"Foo\", package: \"foo\", moduleAliases: [\"Foo\": \"Foo\"])",
        "Other.Dependency.product(name: \"Foo\", package: \"foo\", moduleAliases: [\"Foo\": \"Foo\"])",
        ##"Target.Dependency.product(name: "Foo", package: "foo", moduleAliases: [#"Foo"#: #"Foo"#])"##,
        #"Target.Dependency.product(name: "Foo", package: "foo", moduleAliases: ["F\u{6F}o": "Foo"])"#,
        #"Target.Dependency.product(name: "Foo", package: "foo", moduleAliases: ["Fo\(suffix)": "Foo"])"#,
        #"Target.Dependency.product(name: "Foo", package: "foo", moduleAliases: ["Fóo": "Fóo"])"#,
        "#example(Target.Dependency.product(name: \"Foo\", package: \"foo\", moduleAliases: [\"Foo\": \"Foo\"]))",
        "Target.Dependency.product(name: \"Foo\", package: \"foo\", moduleAliases: [\"Foo\": \"Foo\"]",
    ])
    func skipsOtherForms(expression: String) throws {
        let source = "import PackageDescription\nlet d = " + expression
        #expect(IdentityModuleAliasRule().validate(file: try makeFile(source)).isEmpty)
    }

    @Test(.temporaryDirectory, arguments: [
        "@Example var d = Target.Dependency.product(name: \"Foo\", package: \"foo\", " +
            "moduleAliases: [\"Foo\": \"Foo\"])",
        "let d = { @Sendable in Target.Dependency.product(name: \"Foo\", package: \"foo\", " +
            "moduleAliases: [\"Foo\": \"Foo\"]) }",
    ])
    func skipsAttributedContexts(declaration: String) throws {
        let source = "import PackageDescription\n" + declaration
        #expect(IdentityModuleAliasRule().validate(file: try makeFile(source)).isEmpty)
    }

    @Test(.temporaryDirectory)
    func reportsUTF16ColumnAfterNonASCIIText() throws {
        let source = "import PackageDescription\nlet emoji = \"😀\"; let d = " +
            "Target.Dependency.product(name: \"Foo\", package: \"foo\", moduleAliases: [\"Foo\": \"Foo\"])"
        let violations = IdentityModuleAliasRule().validate(file: try makeFile(source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
        #expect(violations.first?.location.character == 98)
    }
}
