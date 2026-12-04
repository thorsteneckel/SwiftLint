import Foundation
import SwiftLintCore
import SwiftSyntax

protocol RestrictedSymbolRule: AnalyzerRule {
    static func acceptsSymbolPath(componentCount: Int) -> Bool
}

struct ConfiguredSymbolAlternatives<Parent: RestrictedSymbolRule>: Equatable, Sendable,
    AcceptableByConfigurationElement {
    let alternatives: [String: String]

    init() {
        alternatives = [:]
    }

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let entries = value as? [String: String] else { throw .invalidConfiguration(ruleID: ruleID) }
        for (symbol, alternative) in entries {
            let components = symbol.split(separator: ".", omittingEmptySubsequences: false)
            guard Parent.acceptsSymbolPath(componentCount: components.count), components.allSatisfy({ !$0.isEmpty }),
                  !symbol.contains(where: \.isWhitespace),
                  !alternative.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw .invalidConfiguration(ruleID: ruleID)
            }
        }
        alternatives = entries
    }

    func asOption() -> OptionType {
        guard !alternatives.isEmpty else { return .symbol("{}") }
        return .nest {
            for (symbol, alternative) in alternatives.sorted(by: { $0.key < $1.key }) {
                symbol => .string(alternative)
            }
        }
    }

    func violations(
        in file: SwiftLintFile,
        compilerArguments: [String],
        severity: ViolationSeverity
    ) -> [StyleViolation] {
        guard !alternatives.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Parent.identifier).print()
            return []
        }
        let names = alternatives.keys.compactMap { key in
            key.split(separator: ".").last?.prefix { $0 != "(" }.description
        }
        let visitor = SymbolReferenceVisitor(names: Set(names))
        visitor.walk(file.syntaxTree)
        return visitor.references.compactMap { token in
            guard let resolved = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments),
                  Parent.acceptsSymbolPath(componentCount: resolved.components.count) else { return nil }
            let member = resolved.components.joined(separator: ".")
            guard let alternative = alternatives[member] else { return nil }
            return StyleViolation(ruleDescription: Parent.description, severity: severity,
                                  location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia),
                                  reason: "For `\(member)`, use `\(alternative)`")
        }
    }
}

private final class SymbolReferenceVisitor: SyntaxVisitor {
    let names: Set<String>
    var references = [TokenSyntax]()

    init(names: Set<String>) {
        self.names = names
        super.init(viewMode: .sourceAccurate)
    }

    override func visitPost(_ node: DeclReferenceExprSyntax) {
        guard let name = Identifier(node.baseName)?.name, names.contains(name) else { return }
        references.append(node.baseName)
    }
}
