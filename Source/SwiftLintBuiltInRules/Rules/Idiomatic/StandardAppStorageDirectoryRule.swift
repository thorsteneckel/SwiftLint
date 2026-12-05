import SwiftLintCore
import SwiftSyntax

struct StandardAppStorageDirectoryRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "standard_app_storage_directory",
        name: "Standard App Storage Directory",
        description: "Resolve a named app storage directory with its Foundation search-path key",
        rationale: """
            An Apple application that needs its Caches, Application Support or Documents directory should ask
            FileManager for that directory in the user domain. HOME can be missing or supplied by the launching
            process, and its layout can diverge from the system or sandbox location. The directory lookup has
            its own failure policy. Choose how to handle an unavailable directory or migrate existing data.
            A command-line tool can intentionally use an overridden home for its own files.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func documentsDirectory() -> URL {
                URL(fileURLWithPath: NSHomeDirectory() + "/Documents", isDirectory: true)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import AppKit
            final class Delegate: NSObject, NSApplicationDelegate {
                var ↓documentsDirectory: URL {
                    URL(fileURLWithPath: NSHomeDirectory() + "/Documents", isDirectory: true)
                }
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
        let finder = AppDirectoryVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(symbols: symbols, constants: finder.constants, types: types,
                                    bytes: bytes) else { return nil }
            let position = candidate.name.positionAfterSkippingLeadingTrivia
            let reason = "Ask FileManager for .\(candidate.role.rawValue) in .userDomainMask"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position), reason: reason)
        }
    }
}

private final class AppDirectoryVisitor: SyntaxVisitor {
    var candidates = [NamedAppStorageDirectory]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
        if let match = NamedAppStorageDirectory(variable: node) {
            candidates.append(match)
        }
    }

    override func visitPost(_ node: OptionalBindingConditionSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionDeclSyntax) {
        if let match = NamedAppStorageDirectory(function: node) {
            candidates.append(match)
        }
    }
}
