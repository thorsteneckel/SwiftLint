import Foundation
import SwiftLintCore
import SwiftSyntax

struct SwiftLintFileSourcePathRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "swiftlint_file_source_path",
        name: "SwiftLint File Source Path",
        description: "Use the SwiftLint file's optional path to identify its source",
        rationale: """
            A rule can read `file.path` directly when it needs the source URL. Reading
            `file.file.path` reaches into the underlying SourceKitten representation. Constructing
            `Location(file:position:)` only to read `.file` also computes a diagnostic position.
            Keep the location when you need its line or character. Handle a missing source URL for
            in-memory inputs, and convert the URL to a filesystem string only where required.
            """,
        kind: .idiomatic,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        func components(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments)?.components
        }
        return visitor.candidates.compactMap { candidate -> StyleViolation? in
            let matches: Bool
            switch candidate {
            case let .backing(member, path):
                matches = components(member) == ["SwiftLintCore", "SwiftLintFile", "file"] &&
                    components(path) == ["SourceKittenFramework", "File", "path"]
            case let .location(label, initializer, member):
                matches = components(label) == ["SwiftLintCore", "Location", initializer] &&
                    components(member) == ["SwiftLintCore", "Location", "file"]
            }
            guard matches else { return nil }
            let location = Location(file: file, position: candidate.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private enum Candidate {
        case backing(TokenSyntax, TokenSyntax)
        case location(TokenSyntax, String, TokenSyntax)

        var name: TokenSyntax {
            switch self {
            case let .backing(_, name), let .location(_, _, name): name
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: MemberAccessExprSyntax) {
            let name = node.declName.baseName
            if name.text == "path", let access = node.base?.as(MemberAccessExprSyntax.self),
               access.declName.baseName.text == "file" {
                candidates.append(.backing(access.declName.baseName, name))
            } else if name.text == "file", let call = node.base?.as(FunctionCallExprSyntax.self),
                      call.arguments.count == 2, let first = call.arguments.first?.label, first.text == "file",
                      let second = call.arguments.last?.label?.text,
                      ["byteOffset", "characterOffset", "position"].contains(second) {
                candidates.append(.location(first, "init(file:\(second):)", name))
            }
        }
    }
}
