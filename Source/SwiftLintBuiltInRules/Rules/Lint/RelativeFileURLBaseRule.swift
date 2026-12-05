import SwiftLintCore
import SwiftSyntax

struct RelativeFileURLBaseRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "relative_file_url_base",
        name: "Relative File URL Base",
        description: "Use the supplied file URL base when resolving a known relative file path",
        rationale: """
            A file URL constructed from a relative path can resolve against the process working directory.
            If a resolver accepts a URL with the relativeTo argument label, use the caller's intended base.
            Validate a local file URL where appropriate. A directory base resolves a child in that directory,
            while a base identifying a file resolves the child alongside it. Keep the directory hint and
            request absoluteURL when the result should have no base. No symbolic-link traversal is required.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func config(relativeTo base: URL) -> URL {
                URL(fileURLWithPath: "Resources/config.json", relativeTo: base).absoluteURL
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func config(relativeTo base: URL) -> URL {
                URL(↓fileURLWithPath: "Resources/config.json").absoluteURL
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard AppleCompilerTarget.matches(compilerArguments), let tree = file.foldedSyntaxTree else { return [] }
        let finder = RelativeBaseVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard let reason = candidate.reason(symbols: symbols, types: types, bytes: bytes) else { return nil }
            let location = Location(file: file, position: candidate.label.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private final class RelativeBaseVisitor: SyntaxVisitor {
    var candidates = [RelativeFileURLBase]()

    override func visitPost(_ node: FunctionDeclSyntax) {
        if let match = RelativeFileURLBase(node) {
            candidates.append(match)
        }
    }
}
