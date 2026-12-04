import Foundation
import SwiftLintCore
import SwiftSyntax

/// Source-control dependency declarations selected by the manifest compiler.
final class ManifestPackageDependency: SyntaxVisitor {
    var constants = FileLocalConstants()
    private var candidates = [(call: FunctionCallExprSyntax, url: LabeledExprSyntax)]()

    static func find(
        in file: SwiftLintFile, arguments: [String], ruleID: String
    ) -> (declarations: [(call: FunctionCallExprSyntax, url: LabeledExprSyntax)], constants: FileLocalConstants)? {
        let versioned = #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#
        guard let path = file.path, path.lastPathComponent == "Package.swift" ||
                path.lastPathComponent.wholeMatch(of: versioned) != nil else { return nil }
        guard !arguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: ruleID).print()
            return nil
        }
        let visitor = ManifestPackageDependency(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let declarations = visitor.candidates.filter { candidate in
            guard let label = candidate.url.label,
                  let symbol = ResolvedSymbolPath(at: label, in: path, compilerArguments: arguments),
                  symbol.components.count == 4, symbol.components.last?.hasPrefix("package(") == true else {
                return false
            }
            return symbol.components.starts(with: ["PackageDescription", "Package", "Dependency"])
        }
        return (declarations, visitor.constants)
    }

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard let url = node.arguments.first(where: { $0.label?.text == "url" }),
              let callee = node.calledExpression.lastToken(viewMode: .sourceAccurate), callee.text == "package" else {
            return
        }
        candidates.append((node, url))
    }
}
