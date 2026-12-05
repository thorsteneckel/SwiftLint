import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OverwrittenPackagePropertyRuleTests {
    private let manifest = """
        import PackageDescription
        let manifest = Package(name: "Original")
        """

    @Test(.temporaryDirectory)
    func reportsTheEarlierAssignmentInEachPair() throws {
        let source = manifest + """

            manifest.name = "First"
            manifest.name = "Second"
            manifest.name = "Third"
            manifest.dependencies = []
            manifest.dependencies = []
            """
        let violations = try lint(source)
        #expect(violations.compactMap(\.location.line) == [3, 4, 6])
        #expect(violations.compactMap(\.location.character) == [10, 10, 10])
    }

    @Test(.temporaryDirectory)
    func acceptsQualifiedConstructionWithOtherImports() throws {
        let source = """
            import Foundation
            import PackageDescription
            let model = PackageDescription.Package(name: "Original")
            model.pkgConfig = "lib"
            model.pkgConfig = nil
            """
        #expect(try lint(source).count == 1)
        #expect(try lint(source, filename: "Source.swift").isEmpty)
    }

    @Test(.temporaryDirectory, arguments: [
        "print(manifest.name)",
        "manifest.name += \"Extra\"",
        "manifest.name = computeName()",
        #"manifest.name = "\(manifest.name)""#,
        "let alias = manifest",
        "manifest.pkgConfig = nil",
    ])
    func skipsInterveningOperations(_ operation: String) throws {
        let source = [manifest, #"manifest.name = "First""#, operation, #"manifest.name = "Last""#]
            .joined(separator: "\n")
        #expect(try lint(source).isEmpty)
    }

    @Test(.temporaryDirectory)
    func skipsBranchesAliasesAndShadowedTypes() throws {
        let writes = "\nmanifest.name = \"First\"\nmanifest.name = \"Last\""
        #expect(try lint(manifest + "\n#if DEBUG" + writes + "\n#endif").isEmpty)
        #expect(try lint(manifest + "\nstruct Package {}" + writes).isEmpty)
        #expect(try lint("import OtherModule\n" + manifest + writes).isEmpty)
        #expect(try lint("let manifest = Package(name: \"Original\")" + writes).isEmpty)
        #expect(try lint(manifest + "\nlet alias = manifest" +
            writes.replacingOccurrences(of: "manifest.", with: "alias.")).isEmpty)
    }

    private func lint(_ source: String, filename: String = "Package.swift") throws -> [StyleViolation] {
        let url = URL.cwd.appending(path: filename, directoryHint: .notDirectory)
        try source.write(to: url, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: url, isTestFile: true))
        return OverwrittenPackagePropertyRule().validate(file: file)
    }
}
