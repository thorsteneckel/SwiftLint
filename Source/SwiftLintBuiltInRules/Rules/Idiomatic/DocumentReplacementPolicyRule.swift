import SwiftLintCore
import SwiftSyntax

struct DocumentReplacementPolicyRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "document_replacement_policy",
        name: "Document Replacement Policy",
        description: "Choose an explicit metadata and backup policy for a Foundation document replacement",
        rationale: """
            FileManager can replace one document with another while preserving selected original metadata or
            using the replacement's metadata. A named backup is normally removed after a successful operation.
            Spell out the intended options and backup name. A coordinated removal followed by a move can lose
            the original if the move fails. Review the error and metadata contracts before choosing replacement.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func replace(_ old: URL, with new: URL) throws {
                _ = try FileManager.default.replaceItemAt(old, withItemAt: new, backupItemName: nil, options: [])
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func replace(_ old: URL, with new: URL) throws {
                _ = try FileManager.default.↓replaceItemAt(old, withItemAt: new)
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
        let finder = ReplacementVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.resolves(file: symbols, constants: finder.constants, types: types),
                  candidate.verify(bytes: bytes, file: symbols) else { return nil }
            let location = Location(file: file, position: candidate.token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: candidate.reason)
        }
    }
}

private final class ReplacementVisitor: SyntaxVisitor {
    var candidates = [DocumentReplacement]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if let candidate = DocumentReplacement(node) {
            candidates.append(candidate)
        }
    }
}
