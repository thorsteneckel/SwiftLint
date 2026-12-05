import SwiftLintCore
import SwiftSyntax

struct DirectoryPathPrefixRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "directory_path_prefix",
        name: "Directory Path Prefix",
        description: "Use complete path components or a filesystem relationship to determine directory membership",
        rationale: """
            A character prefix can end in the middle of a component and can include the directory itself.
            For lexical containment, compare the roots and complete components, with an explicit choice about
            equality. For existing items, FileManager.getRelationship distinguishes contains, same and other,
            and reports lookup errors. Volume case behavior and symbolic links can change the relationship.
            A prior path check cannot guarantee that a later open refers to the same item.

            This analyzer checks a Foundation URLRelationship classification or a Boolean function named
            isDescendant, isDescendantOf, isDescendantOrEqual, isSubdirectory or isContainedInDirectory.
            Both operands must be local file URLs or System.FilePath values.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import System
            func isDescendantOrEqual(_ child: FilePath, of root: FilePath) -> Bool {
                child.root == root.root && child.components.starts(with: root.components)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import System
            func isSubdirectory(_ child: FilePath, of root: FilePath) -> Bool {
                child.string.↓hasPrefix(root.string)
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
        let finder = DirectoryPrefixVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.candidates.compactMap { candidate in
            guard let reason = candidate.reason(symbols: symbols, constants: finder.constants, types: types)
            else { return nil }
            let name = candidate.member.declName.baseName
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: name.positionAfterSkippingLeadingTrivia),
                                  reason: reason)
        }
    }
}

private final class DirectoryPrefixVisitor: SyntaxVisitor {
    var candidates = [DirectoryPathPrefix]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionDeclSyntax) {
        if let match = DirectoryPathPrefix(node) {
            candidates.append(match)
        }
    }
}
