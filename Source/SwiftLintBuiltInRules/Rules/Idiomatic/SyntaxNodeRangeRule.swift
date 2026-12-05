import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct SyntaxNodeRangeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "syntax_node_range",
        name: "Syntax Node Range",
        description: "Use the SwiftSyntax node's range for matching source boundaries",
        rationale: """
            Use `node.range` for `node.position..<node.endPosition`. Use `node.trimmedRange` when
            both bounds exclude trivia. The latter omits leading comments and whitespace as well as trailing trivia.

            The analyzer checks the replacement against the imported SwiftSyntax version and the surrounding
            expression's type. A `Range<Int>` of UTF-8 byte offsets, a visible character range, or a range
            spanning two nodes can describe a different operation.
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
        guard visitor.ranges.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.ranges.compactMap { range in
            guard let result = types[range.node], result == "Swift.Range<SwiftSyntax.AbsolutePosition>",
                  range.usesSwiftSyntaxBounds(in: path, arguments: compilerArguments),
                  range.verifies(resultType: result, in: file, path: path, arguments: compilerArguments)
            else { return nil }
            let reason = "Use `\(range.receiver.text).\(range.property)` for these SwiftSyntax source boundaries"
            let location = Location(file: file, position: range.lower.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private struct Bounds {
        let node: InfixOperatorExprSyntax
        let receiver: TokenSyntax
        let lower: TokenSyntax
        let upper: TokenSyntax
        let operation: TokenSyntax
        let property: String

        init?(_ node: InfixOperatorExprSyntax) {
            guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "..<",
                  let lhs = node.leftOperand.as(MemberAccessExprSyntax.self),
                  let rhs = node.rightOperand.as(MemberAccessExprSyntax.self),
                  let receiver = lhs.base?.as(DeclReferenceExprSyntax.self)?.baseName,
                  rhs.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == receiver.text
            else { return nil }
            lower = lhs.declName.baseName
            upper = rhs.declName.baseName
            switch (lower.text, upper.text) {
            case ("position", "endPosition"): property = "range"
            case ("positionAfterSkippingLeadingTrivia", "endPositionBeforeTrailingTrivia"): property = "trimmedRange"
            default: return nil
            }
            self.receiver = receiver
            self.node = node
            operation = token
        }

        func usesSwiftSyntaxBounds(in path: URL, arguments: [String]) -> Bool {
            func symbol(_ token: TokenSyntax) -> ResolvedSymbolPath? {
                ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)
            }
            guard let declaration = symbol(receiver)?.declarationText,
                  declaration.hasPrefix("let ") || declaration.hasPrefix(receiver.text + ": "),
                  let standard = symbol(operation), standard.components.first == "Swift",
                  standard.components.last == "..<(_:_:)" else { return false }
            return [lower, upper].allSatisfy { token in
                guard let member = symbol(token) else { return false }
                return member.components.first == "SwiftSyntax" && member.components.last == token.text
            }
        }

        func verifies(resultType: String, in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = node.endPositionBeforeTrailingTrivia.utf8Offset
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(start..<end, with: "\(receiver.text).\(property)".utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let position = AbsolutePosition(utf8Offset: start + receiver.text.utf8.count + 1)
            guard let token = Parser.parse(source: source).token(at: position),
                  let access = token.parent?.parent?.as(MemberAccessExprSyntax.self) else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                guard let selected = ResolvedSymbolPath(at: token, in: virtual, compilerArguments: inputs),
                      selected.components.first == "SwiftSyntax", selected.components.last == property
                else { return false }
                return SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)[access] == resultType
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var ranges = [Bounds]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let range = Bounds(node) {
                ranges.append(range)
            }
        }
    }
}
