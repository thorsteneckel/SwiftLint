import SwiftLintCore
import SwiftSyntax

struct FileHandleReadingURLRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_handle_reading_url",
        name: "File Handle Reading URL",
        description: "Open a known local file URL using try? FileHandle(forReadingFrom:) to preserve nil on failure",
        rationale: """
            Foundation can open a local file URL directly. When replacing its path-based failable initializer,
            use try? to preserve optional failure handling. The analyzer follows immutable, directly initialized
            file URLs rooted in NUL-free literal paths or Foundation's default file-manager directories.
            Embedded NULs can give the path and URL APIs different behavior. Relative URLs can also inherit a
            remote scheme. Arbitrary URLs and dynamically constructed paths need additional context.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc open(_ url: URL) -> FileHandle? { FileHandle(forReadingAtPath: url.path) }",
            "import Foundation\nlet handle = FileHandle(forReadingAtPath: \"/tmp/input\")",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet url = URL(fileURLWithPath: \"in\")\n_ = ↓FileHandle(forReadingAtPath: url.path)",
            "import Foundation\nlet handle = ↓FileHandle(forReadingAtPath: URL(fileURLWithPath: \"input\").path)",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = PathOpenings(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        return finder.openings.compactMap { opening in
            guard symbols.isFoundation(opening.handle, owner: .handle, matching: { $0 == "init(forReadingAtPath:)" }),
                  symbols.isFoundation(opening.path, owner: .url, matching: { $0 == "path" }),
                  symbols.isLocalURL(opening.base, constants: finder.constants) else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: opening.position)
            )
        }
    }
}

private struct PathOpening {
    let position: AbsolutePosition
    let handle: TokenSyntax
    let path: TokenSyntax
    let base: ExprSyntax
}

private final class PathOpenings: SyntaxVisitor {
    var openings = [PathOpening]()
    var constants = FileLocalConstants()

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        constants.record(node)
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let argument = node.arguments.onlyElement, argument.label?.text == "forReadingAtPath",
              let member = argument.expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "path",
              let base = member.base, let callee = node.calledExpression.lastToken(viewMode: .sourceAccurate),
              ["FileHandle", "init"].contains(callee.text) else { return .visitChildren }
        openings.append(PathOpening(
            position: node.positionAfterSkippingLeadingTrivia, handle: callee,
            path: member.declName.baseName, base: base
        ))
        return .visitChildren
    }
}
