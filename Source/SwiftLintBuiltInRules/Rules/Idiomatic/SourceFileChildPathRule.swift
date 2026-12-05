import SwiftLintCore
import SwiftSyntax

struct SourceFileChildPathRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "source_file_child_path",
        name: "Source File Child Path",
        description: "Use the containing directory of #filePath to construct a source-relative child path",
        rationale: """
            #filePath identifies a source file. Start a checkout-relative file URL at the directory returned by
            deletingLastPathComponent(), or remove the final component of a System.FilePath. Append each child
            with the corresponding component API, preserving the intended directory hint. Use a resource bundle
            when the file is shipped in a package. The check requires an absolute compiler input and skips
            remapped source locations. A path assembled solely for a message has no filesystem contract.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            let sample = root.appendingPathComponent("fixture.txt")
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let sample = URL(fileURLWithPath: #filePath ↓+ "/fixture.txt")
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
        guard AppleCompilerTarget.matches(compilerArguments), compilerArguments.contains(path.filepath),
              !compilerArguments.contains(where: { $0.hasPrefix("-file-prefix-map") }),
              let tree = file.foldedSyntaxTree else { return [] }
        let finder = SourceChildVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard finder.hasFileMacro, !finder.remapsLocation, !finder.calls.isEmpty else { return [] }
        let resolver = SourceFileChildPath(constants: finder.constants,
                                           symbols: .init(path: path, arguments: compilerArguments),
                                           types: .init(file: path, compilerArguments: compilerArguments))
        var seen = Set<AbsolutePosition>()
        return finder.calls.compactMap { call in
            guard let match = resolver.diagnostic(for: call),
                  seen.insert(match.token.positionAfterSkippingLeadingTrivia).inserted else { return nil }
            let location = Location(file: file, position: match.token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: match.reason)
        }
    }
}

private final class SourceChildVisitor: SyntaxVisitor {
    var calls = [FunctionCallExprSyntax]()
    var constants = FileLocalConstants()
    var hasFileMacro = false
    var remapsLocation = false

    override func visitPost(_ node: MacroExpansionExprSyntax) {
        if node.macroName.text == "filePath" {
            hasFileMacro = true
        }
    }

    override func visitPost(_: PoundSourceLocationSyntax) { remapsLocation = true }

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard let argument = node.arguments.first else { return }
        if let label = argument.label, ["filePath", "fileURLWithPath", "atPath"].contains(label.text) {
            calls.append(node)
        } else if argument.label == nil, node.arguments.count == 1 {
            calls.append(node)
        }
    }
}
