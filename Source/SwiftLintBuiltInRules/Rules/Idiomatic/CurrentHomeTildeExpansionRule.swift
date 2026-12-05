import SwiftLintCore
import SwiftSyntax

struct CurrentHomeTildeExpansionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "current_home_tilde_expansion",
        name: "Current Home Tilde Expansion",
        description: "Use the Foundation home-directory lookup when expanding only a literal tilde",
        rationale: """
            Foundation.NSHomeDirectory() provides the home path for the current process and its sandbox.
            An NSString consisting of a single tilde requests this same path. Preserve the existing URL
            constructor, directory hint and relative base when a path is used to create a file URL.
            Expanding a user-supplied path, a named user, or a suffix after a tilde has a different purpose.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func expand(_ path: String) -> String {
                (path as NSString).expandingTildeInPath
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func currentDirectory() -> String {
                ("~" as NSString).↓expandingTildeInPath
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
        let finder = TildeExpansionVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(path: path, arguments: compilerArguments, constants: finder.constants,
                                    types: types, bytes: bytes) else { return nil }
            let name = candidate.member.declName.baseName
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: name.positionAfterSkippingLeadingTrivia),
                                  reason: "Use Foundation.NSHomeDirectory() for the current home path")
        }
    }
}

private final class TildeExpansionVisitor: SyntaxVisitor {
    var candidates = [CurrentHomeTilde]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: MemberAccessExprSyntax) {
        if let match = CurrentHomeTilde(node) {
            candidates.append(match)
        }
    }
}
