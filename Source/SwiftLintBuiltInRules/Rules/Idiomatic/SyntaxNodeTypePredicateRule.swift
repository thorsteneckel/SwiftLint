import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct SyntaxNodeTypePredicateRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "syntax_node_type_predicate",
        name: "Syntax Node Type Predicate",
        description: "Use a SwiftSyntax node's is(_:) predicate for a Boolean test of one syntax type",
        rationale: """
            A comparison with one concrete SyntaxKind or a cast compared with nil asks whether a node has
            a particular type. SwiftSyntax offers is(_:) for this purpose. When the following code needs
            fields of the typed node, bind the result of as(_:) once. A switch over kinds can express a
            multi-way decision. The analyzer verifies the proposed predicate in the current compilation.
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
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        return visitor.comparisons.compactMap { comparison in
            guard let predicate = comparison.predicate(path: path, arguments: compilerArguments),
                  comparison.verifies(predicate, in: file, path: path, arguments: compilerArguments) else { return nil }
            let reason = "Test the node with " + predicate.text
            let location = Location(file: file, position: comparison.member.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private struct Predicate {
        let text: String
        let methodOffset: Int
        let typeOffset: Int
        let typeName: String
    }

    private struct Comparison {
        let node: InfixOperatorExprSyntax
        let operationToken: TokenSyntax
        let receiver: ExprSyntax
        let member: TokenSyntax
        let target: TokenSyntax
        let cast: Bool

        init?(_ node: InfixOperatorExprSyntax) {
            guard let operationToken = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["==", "!="].contains(operationToken.text) else { return nil }
            self.node = node
            self.operationToken = operationToken
            for (lhs, rhs) in [(node.leftOperand, node.rightOperand), (node.rightOperand, node.leftOperand)] {
                if rhs.is(NilLiteralExprSyntax.self), let call = lhs.as(FunctionCallExprSyntax.self),
                   let method = call.calledExpression.as(MemberAccessExprSyntax.self), let base = method.base,
                   method.declName.baseName.text == "as", let item = call.arguments.onlyElement, item.label == nil,
                   let type = item.expression.as(MemberAccessExprSyntax.self), type.declName.baseName.text == "self",
                   let target = type.base?.lastToken(viewMode: .sourceAccurate) {
                    receiver = base
                    member = method.declName.baseName
                    self.target = target
                    cast = true
                    return
                }
                if let field = lhs.as(MemberAccessExprSyntax.self), let base = field.base,
                   field.declName.baseName.text == "kind", let value = rhs.as(MemberAccessExprSyntax.self) {
                    receiver = base
                    member = field.declName.baseName
                    target = value.declName.baseName
                    cast = false
                    return
                }
            }
            return nil
        }

        func predicate(path: URL, arguments: [String]) -> Predicate? {
            func symbol(_ token: TokenSyntax) -> [String]? {
                ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components
            }
            guard let owner = symbol(member), owner.count == 3, owner.first == "SwiftSyntax",
                  owner.last == (cast ? "as(_:)" : "kind"), let operand = symbol(target),
                  let operation = symbol(operationToken), let comparison = operation.last,
                  comparison == operationToken.text + "(_:_:)"
            else { return nil }
            let typeName: String
            if cast {
                guard operation == ["Swift", "Optional", comparison], operand.count == 2,
                      operand.first == "SwiftSyntax", let type = operand.last, type.hasSuffix("Syntax")
                else { return nil }
                typeName = type
            } else {
                guard operation == ["SwiftSyntax", "SyntaxKind", comparison] ||
                    operation == ["Swift", "Equatable", comparison],
                    operand == ["SwiftSyntax", "SyntaxKind", target.text],
                    let first = target.text.first, first.isLetter else { return nil }
                typeName = target.text == "abiAttributeArguments" ? "ABIAttributeArgumentsSyntax" :
                    first.uppercased() + target.text.dropFirst() + "Syntax"
            }
            let negated = cast ? operationToken.text == "==" : operationToken.text == "!="
            let prefix = (negated ? "!" : "") + receiver.trimmedDescription + "."
            let method = "is(SwiftSyntax."
            return Predicate(text: prefix + method + typeName + ".self)", methodOffset: prefix.utf8.count,
                             typeOffset: prefix.utf8.count + method.utf8.count, typeName: typeName)
        }

        func verifies(_ predicate: Predicate, in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = node.endPositionBeforeTrailingTrivia.utf8Offset
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(start..<end, with: predicate.text.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let tree = Parser.parse(source: source)
            guard let method = tree.token(at: AbsolutePosition(utf8Offset: start + predicate.methodOffset)),
                  let type = tree.token(at: AbsolutePosition(utf8Offset: start + predicate.typeOffset))
            else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                let selected = ResolvedSymbolPath(at: method, in: virtual, compilerArguments: inputs)?.components
                let result = ResolvedSymbolPath(at: type, in: virtual, compilerArguments: inputs)?.components
                return selected?.first == "SwiftSyntax" && selected?.last == "is(_:)" &&
                    result == ["SwiftSyntax", predicate.typeName]
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var comparisons = [Comparison]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let comparison = Comparison(node) {
                comparisons.append(comparison)
            }
        }
    }
}
