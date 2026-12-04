import Foundation
import SwiftLintCore
import SwiftSyntax

/// Dependency source declarations selected by the manifest compiler.
final class ManifestPackageDependency: SyntaxVisitor {
    var constants = FileLocalConstants()
    private var sourceLabels: Set<String> = ["url"]
    private var candidates = [(call: FunctionCallExprSyntax, source: LabeledExprSyntax)]()

    static func find(
        in file: SwiftLintFile, arguments: [String], ruleID: String, labels: Set<String> = ["url"]
    ) -> (declarations: [(call: FunctionCallExprSyntax, source: LabeledExprSyntax)], constants: FileLocalConstants)? {
        let versioned = #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#
        guard let path = file.path, path.lastPathComponent == "Package.swift" ||
                path.lastPathComponent.wholeMatch(of: versioned) != nil else { return nil }
        guard !arguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: ruleID).print()
            return nil
        }
        let visitor = ManifestPackageDependency(viewMode: .sourceAccurate)
        visitor.sourceLabels = labels
        visitor.walk(file.syntaxTree)
        let declarations = visitor.candidates.filter { candidate in
            guard let label = candidate.source.label,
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
        guard let source = node.arguments.first(where: { $0.label.map { sourceLabels.contains($0.text) } == true }),
              let callee = node.calledExpression.lastToken(viewMode: .sourceAccurate), callee.text == "package" else {
            return
        }
        candidates.append((node, source))
    }
}
