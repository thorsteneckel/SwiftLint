import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SortedPackageDependencyURLsRuleTests {
    private func makeFile(_ source: String, name: String = "Package.swift") throws -> SwiftLintFile {
        let url = URL.cwd.appending(path: name, directoryHint: .notDirectory)
        try source.write(to: url, atomically: true, encoding: .utf8)
        return try #require(SwiftLintFile(path: url, isTestFile: true))
    }

    @Test(.temporaryDirectory)
    func reportsOutOfOrderURLAndConfigurableSeverity() throws {
        let source = """
        import PackageDescription
        let package = Package(name: "Example", dependencies: [
            .package(url: "https://z", from: "1.0.0"),
            .package(url: "https://a", from: "1.0.0"),
        ], targets: [])
        """
        let file = try makeFile(source)
        let violations = SortedPackageDependencyURLsRule().validate(file: file)
        let errorRule = try SortedPackageDependencyURLsRule(configuration: ["severity": "error"])
        #expect(violations.count == 1)
        #expect(violations.first?.severity == .warning)
        #expect(violations.first?.location.line == 4)
        #expect(violations.first?.location.character == 19)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: SortedPackageDependencyURLsRule.identifier)) {
            try SortedPackageDependencyURLsRule(configuration: ["severity": "invalid"])
        }
    }

    @Test(.temporaryDirectory)
    func respectsBytewiseCaseAndEqualURLs() throws {
        let source = """
        import PackageDescription
        let package = Package(dependencies: [
            .package(url: "https://a", from: "1"),
            .package(url: "https://A", from: "1"),
            .package(url: "https://A", from: "1"),
        ])
        """
        let violations = SortedPackageDependencyURLsRule().validate(file: try makeFile(source))
        #expect(violations.map(\.location.line) == [4])
    }

    @Test(.temporaryDirectory, arguments: ["\n", "\r", "\r\n"])
    func skipsBlankLineGroups(newline: String) throws {
        let source = [
            "import PackageDescription",
            "let package = Package(dependencies: [",
            "    .package(url: \"https://z\", from: \"1\"),",
            "",
            "    .package(url: \"https://a\", from: \"1\"),",
            "])",
        ].joined(separator: newline)
        #expect(SortedPackageDependencyURLsRule().validate(file: try makeFile(source)).isEmpty)
    }

    @Test(.temporaryDirectory, arguments: [
        ".package(url: \"https://z\", from: \"1\"), // group\n    .package(url: \"https://a\", from: \"1\")",
        ".package(url: \"https://z\", from: \"1\"), .package(path: \"local\")",
        ".package(url: \"https://z\", from: \"1\"), .package(url: dynamicURL, from: \"1\")",
        ".package(url: \"https://z\", from: \"1\"), .package(url: \"https://a\", from: version)",
        ".package(url: \"https://z\", from: \"1\"), .package(url: \"https://ä\", from: \"1\")",
        ##".package(url: "https://z", from: "1"), .package(url: #"https://a"#, from: "1")"##,
    ])
    func skipsUnsupportedLists(entries: String) throws {
        let source = "import PackageDescription\nlet p = Package(dependencies: [" + entries + "])"
        #expect(SortedPackageDependencyURLsRule().validate(file: try makeFile(source)).isEmpty)
    }

    @Test(.temporaryDirectory)
    func checksLiteralSwiftPMRequirementForms() throws {
        let source = """
        import PackageDescription
        let package = Package(name: "Example", dependencies: [
            .package(url: "https://z", from: "1.0.0"),
            .package(url: "https://y", exact: "1.0.0"),
            .package(url: "https://x", branch: "main"),
            .package(url: "https://w", revision: "123456"),
            .package(name: "C", url: "https://c", from: "1.0.0"),
            .package(name: "B", url: "https://b", branch: "main"),
            .package(name: "A", url: "https://a", revision: "123456"),
        ])
        """
        let violations = SortedPackageDependencyURLsRule().validate(file: try makeFile(source))
        #expect(violations.map(\.location.line) == [4, 5, 6, 7, 8, 9])
    }

    @Test(.temporaryDirectory, arguments: [
        ".package(url: \"https://z\", branch: branch), .package(url: \"https://a\", from: \"1\")",
        ".package(name: dynamicName, url: \"https://z\", from: \"1\"), " +
            ".package(url: \"https://a\", from: \"1\")",
        ".package(name: \"Named\", url: \"https://z\", exact: \"1\"), " +
            ".package(url: \"https://a\", from: \"1\")",
    ])
    func skipsDynamicAndUnsupportedRequirementForms(entries: String) throws {
        let source = "import PackageDescription\nlet p = Package(dependencies: [" + entries + "])"
        #expect(SortedPackageDependencyURLsRule().validate(file: try makeFile(source)).isEmpty)
    }

    @Test(.temporaryDirectory)
    func reportsEachAdjacentInversion() throws {
        let source = """
        import PackageDescription
        let emoji = "😀"; let p = Package(dependencies: [
            .package(url: "z", from: "1"),
            .package(url: "b", from: "1"), .package(url: "a", from: "1"),
        ])
        """
        let violations = SortedPackageDependencyURLsRule().validate(file: try makeFile(source))
        #expect(violations.map(\.location.line) == [4, 4])
        #expect(violations.map(\.location.character) == [19, 50])
    }

    @Test(.temporaryDirectory)
    func reportsUTF16ColumnAfterNonASCIIText() throws {
        let source = "import PackageDescription\nlet emoji = \"😀\"; let p = Package(dependencies: [" +
            ".package(url: \"z\", from: \"1\"), .package(url: \"a\", from: \"1\")])"
        let violations = SortedPackageDependencyURLsRule().validate(file: try makeFile(source))
        #expect(violations.first?.location.line == 2)
        #expect(violations.first?.location.character == 95)
    }

    @Test(.temporaryDirectory, arguments: [
        "#example(Package(dependencies: [.package(url: \"z\", from: \"1\"), " +
            ".package(url: \"a\", from: \"1\")]))",
        "@Example var p = Package(dependencies: [.package(url: \"z\", from: \"1\"), " +
            ".package(url: \"a\", from: \"1\")])",
        "let p = Package(dependencies: [.package(url: \"z\", from: \"1\"), " +
            ".package(url: \"a\", from: \"1\")]",
    ])
    func skipsMacroAttributeAndMalformedContexts(declaration: String) throws {
        let source = "import PackageDescription\n" + declaration
        #expect(SortedPackageDependencyURLsRule().validate(file: try makeFile(source)).isEmpty)
    }

    @Test(.temporaryDirectory)
    func skipsOtherFilesAndMissingImports() throws {
        let call = "let p = Package(dependencies: [.package(url: \"z\", from: \"1\"), " +
            ".package(url: \"a\", from: \"1\")])"
        let otherFile = try makeFile("import PackageDescription\n" + call, name: "Other.swift")
        let noImport = try makeFile(call)
        #expect(SortedPackageDependencyURLsRule().validate(file: otherFile).isEmpty)
        #expect(SortedPackageDependencyURLsRule().validate(file: noImport).isEmpty)
        #expect(SortedPackageDependencyURLsRule().validate(file: SwiftLintFile(contents: call)).isEmpty)
    }
}
