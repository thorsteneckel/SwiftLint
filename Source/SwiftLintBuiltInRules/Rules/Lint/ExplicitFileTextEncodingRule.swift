import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ExplicitFileTextEncodingRule: AnalyzerRule {
    var configuration = ExplicitFileTextEncodingConfiguration()

    static let description = RuleDescription(
        identifier: "explicit_file_text_encoding",
        name: "Explicit File Text Encoding",
        description: "Read this UTF-8 file with an explicit encoding and handle decoding failures",
        rationale: """
            Foundation can detect the encoding of a file when String is initialized without an encoding.
            For files whose interface specifies UTF-8, pass `encoding: .utf8` and propagate or handle the error
            if the bytes do not satisfy that contract. Configure `utf8_extensions` with the final extensions
            of those files. With an empty list no file format is assumed to require UTF-8.

            The analyzer follows constant paths and known local Foundation file URLs. User-selected documents,
            dynamic paths, remote URLs, binary reads and explicit encoding detection remain available.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc read(_ path: String) throws -> String { try String(contentsOfFile: path) }",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func read() throws -> String { try String(↓contentsOfFile: "settings.json") }
            """.asExample(configuration: ["utf8_extensions": ["json"]]),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !configuration.utf8Extensions.isEmpty else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.reads.compactMap { label, expression in
            guard resolver.hasSymbol(label, owner: "String", names: ["init(" + label.text + ":)"]),
                  let name = resolver.filename(for: expression, isURL: label.text == "contentsOf"),
                  !name.hasSuffix("/"),
                  configuration.utf8Extensions.contains(URL(filePath: name).pathExtension.lowercased())
            else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: label.positionAfterSkippingLeadingTrivia))
        }
    }
}

private extension ExplicitFileTextEncodingRule {
    final class Visitor: SyntaxVisitor {
        var reads = [(TokenSyntax, ExprSyntax)]()
        var constants = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let item = node.arguments.onlyElement, let label = item.label,
                  ["contentsOf", "contentsOfFile"].contains(label.text) else { return }
            reads.append((label, item.expression))
        }
    }

    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func hasSymbol(_ token: TokenSyntax, owner: String, names: Set<String>) -> Bool {
            guard let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components,
                  symbol.count == 3, ["Foundation", "FoundationEssentials"].contains(symbol[0]) else { return false }
            return symbol[1] == owner && names.contains(symbol[2])
        }

        func filename(for expression: ExprSyntax, isURL: Bool) -> String? {
            guard isURL else { return literalPath(expression) }
            var current = expression
            var leaf: String?
            var visited = Set<Int>()
            while let value = constants.value(of: current, in: path, arguments: arguments, visited: &visited) {
                guard let call = value.as(FunctionCallExprSyntax.self) else {
                    return isKnownDirectory(value) ? leaf : nil
                }
                guard let item = call.arguments.onlyElement, let component = literalPath(item.expression)
                else { return nil }
                if let label = item.label, ["fileURLWithPath", "filePath"].contains(label.text) {
                    let names: Set<String> = ["init(fileURLWithPath:)", "init(filePath:directoryHint:relativeTo:)"]
                    return hasSymbol(label, owner: "URL", names: names) ? (leaf ?? component) : nil
                }
                guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                      hasSymbol(member.declName.baseName, owner: "URL",
                                names: ["appendingPathComponent(_:)", "appending(path:directoryHint:)"])
                else { return nil }
                leaf = leaf ?? component
                current = base
            }
            return nil
        }

        private func literalPath(_ expression: ExprSyntax) -> String? {
            var visited = Set<Int>()
            let value = constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
            guard let text = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  !text.isEmpty, !text.utf8.contains(0) else { return nil }
            return text
        }

        private func isKnownDirectory(_ expression: ExprSyntax) -> Bool {
            guard let member = expression.as(MemberAccessExprSyntax.self),
                  let base = member.base?.as(MemberAccessExprSyntax.self),
                  hasSymbol(base.declName.baseName, owner: "FileManager", names: ["default"]) else { return false }
            return hasSymbol(member.declName.baseName, owner: "FileManager",
                             names: ["temporaryDirectory", "homeDirectoryForCurrentUser"])
        }
    }
}
