import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PreferredStringMethodRule: AnalyzerRule {
    var configuration = PreferredStringMethodConfiguration()

    private static let exampleConfig = [
        "method_pairs": [
            [
                "receiver": "Swift.String",
                "original": "main.String.hasStart(_:)",
                "preferred": "Swift.String.hasPrefix(_:)",
            ],
        ],
    ]

    static let description = RuleDescription(
        identifier: "preferred_string_method",
        name: "Preferred String Method",
        description: "Use the project's verified method alias for this concrete string type",
        rationale: """
            Configure `method_pairs` only for operations your project has verified to use equivalent
            Unicode normalization, index units, locale and case behavior. Each pair selects a concrete
            receiver and two module-qualified declaration paths. Use `original_usr` and `preferred_usr`
            to select specific overloads sharing the same argument labels.

            The analyzer typechecks the preferred call in place. It keeps argument order and checks the
            actual receiver, argument types, result and function type, including async and throwing effects.
            A String.Index and an NSString UTF-16 offset or NSRange are different contracts.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: [
            #"func check(_ value: String) -> Bool { value.hasPrefix("x") }"#.asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            """
            extension String { func hasStart(_ text: String) -> Bool { hasPrefix(text) } }
            func check(_ value: String) -> Bool { value.↓hasStart("x") }
            """.asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let pairs = configuration.methodPairs.pairs
        guard let path = file.path, pairs.isNotEmpty else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(names: Set(pairs.map(\.original.name)))
        visitor.walk(file.syntaxTree)
        guard visitor.calls.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.calls.compactMap { call in
            let name = call.member.declName.baseName
            guard let base = call.member.base, let receiver = types[base],
                  let original = ResolvedSymbolPath(at: name, in: path, compilerArguments: compilerArguments),
                  let pair = pairs.first(where: { pair in
                      pair.receiver == receiver && pair.original.path == original.components.joined(separator: ".") &&
                          (pair.originalUSR == nil || pair.originalUSR == original.preciseIdentifier)
                  }), !call.isImplementing(pair.preferred, path: path, arguments: compilerArguments),
                  call.verifies(pair, file: file, path: path, arguments: compilerArguments, types: types)
            else { return nil }
            let reason = "Use `\(pair.preferred.path)` for `\(receiver)`"
            let location = Location(file: file, position: name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private struct Call {
        let call: FunctionCallExprSyntax
        let member: MemberAccessExprSyntax

        func isImplementing(_ preferred: StringMethodPairs.Method, path: URL, arguments: [String]) -> Bool {
            var ancestor = call.parent
            while let node = ancestor {
                if let function = node.as(FunctionDeclSyntax.self), function.name.text == preferred.name {
                    let owner = ResolvedSymbolPath(at: function.name, in: path, compilerArguments: arguments)
                    if owner == nil || owner?.components.joined(separator: ".") == preferred.path {
                        return true
                    }
                }
                ancestor = node.parent
            }
            return false
        }

        func verifies(
            _ pair: StringMethodPairs.Pair,
            file: SwiftLintFile,
            path: URL,
            arguments: [String],
            types: SourceKitExpressionTypes
        ) -> Bool {
            guard let result = types[call], let function = types[member],
                  let base = member.base, let receiver = types[base],
                  let source = editedSource(pair, contents: file.contents) else { return false }
            let tree = Parser.parse(source: source)
            let start = member.declName.baseName.positionAfterSkippingLeadingTrivia
            guard let token = tree.token(at: start), let reference = token.parent?.as(DeclReferenceExprSyntax.self),
                  let after = reference.parent?.as(MemberAccessExprSyntax.self), let newBase = after.base,
                  let proposed = after.parent?.as(FunctionCallExprSyntax.self) else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                guard let target = ResolvedSymbolPath(at: token, in: virtual, compilerArguments: inputs),
                      target.components.joined(separator: ".") == pair.preferred.path,
                      pair.preferredUSR == nil || target.preciseIdentifier == pair.preferredUSR else { return false }
                let resolved = SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)
                guard resolved[newBase] == receiver, resolved[after] == function, resolved[proposed] == result
                else { return false }
                return zip(call.arguments, proposed.arguments).allSatisfy { before, after in
                    guard let prior = types[before.expression] else { return false }
                    return resolved[after.expression] == prior
                }
            }
        }

        private func editedSource(_ pair: StringMethodPairs.Pair, contents: String) -> String? {
            guard call.arguments.count == pair.original.labels.count, call.trailingClosure == nil else { return nil }
            var bytes = Array(contents.utf8)
            func replace(_ token: TokenSyntax, with text: String) {
                let start = token.positionAfterSkippingLeadingTrivia.utf8Offset
                bytes.replaceSubrange(start..<token.endPositionBeforeTrailingTrivia.utf8Offset, with: text.utf8)
            }
            for (index, argument) in call.arguments.enumerated().reversed() {
                let label = pair.preferred.labels[index]
                guard (argument.label?.text ?? "_") == pair.original.labels[index] else { return nil }
                if label == pair.original.labels[index] {
                    continue
                }
                if let old = argument.label, let colon = argument.colon {
                    if label == "_" {
                        replace(colon, with: "")
                    }
                    replace(old, with: label == "_" ? "" : label)
                } else {
                    let start = argument.expression.positionAfterSkippingLeadingTrivia.utf8Offset
                    bytes.insert(contentsOf: (label + ": ").utf8, at: start)
                }
            }
            replace(member.declName.baseName, with: pair.preferred.name)
            return String(bytes: bytes, encoding: .utf8)
        }
    }

    private final class Visitor: SyntaxVisitor {
        let names: Set<String>
        var calls = [Call]()

        init(names: Set<String>) {
            self.names = names
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  names.contains(member.declName.baseName.text) else { return }
            calls.append(Call(call: node, member: member))
        }
    }
}
