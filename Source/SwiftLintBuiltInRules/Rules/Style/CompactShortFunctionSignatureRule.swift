import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct CompactShortFunctionSignatureRule: Rule {
    var configuration = CompactFunctionSignatureConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "compact_short_function_signature",
        name: "Compact Short Function Signature",
        description: "Review simple multiline function signatures that fit on a projected line",
        rationale: """
            This optional project style reviews a narrow subset of multiline function declarations. It includes
            only functions without attributes, modifiers, generics, or default values, using simple unqualified
            parameter and result types. Malformed declarations, conditional-compilation branches and macro or
            attribute arguments are skipped. Initializers and other declarations are not checked. This intentionally
            does not cover every signature.

            The rule projects the complete first through last signature lines by replacing each line ending and
            subsequent indentation with one space. Existing spaces, indentation before the function, and the final
            line's suffix are retained. The projection is counted as Swift characters, like `line_length`, and is
            reported only when it does not exceed `max_line_length` (default 120). Tabs or the raw text markers `//`,
            `/*`, or `#` on any projected line cause a conservative skip, including when those markers are inside
            a string in the final-line suffix. Comments and directives on other lines do not automatically exclude a
            declaration; in particular, a preceding `#sourceLocation` is not treated as an enclosing branch.
            This projection does not predict formatter output and no automatic correction is provided.

            Coordinate this style with the actual formatter and `multiline_parameters`: settings that require one
            parameter per line conflict with this advisory. The line-width limit is a project choice, not a claim
            about the configured formatter or complete coverage of another linter's policy.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f(a: Int) {}",
            "func f(\n    a: Int // context\n) {}",
            "func f<T>(\n    a: T\n) {}",
            "func f(\n    a: Int = 1\n) {}",
            "public func f(\n    a: Int\n) {}",
        ]),
        triggeringExamples: #examples([
            "func ↓f(\n    a: Int\n) {}",
            "func ↓f(\n    a: Int,\n    b: String\n) async throws -> Bool { true }",
        ])
    )
}

private extension CompactShortFunctionSignatureRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var sourceBytes = Array(file.contents.utf8)

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, node.funcKeyword.presence == .present, node.name.presence == .present,
                  node.attributes.isEmpty, node.modifiers.isEmpty,
                  node.genericParameterClause == nil, node.genericWhereClause == nil,
                  !hasExcludedAncestor(node),
                  node.signature.parameterClause.parameters.allSatisfy(isSimpleParameter),
                  node.signature.returnClause.map({ isSimpleType($0.type) }) ?? true,
                  let projected = projectedLine(node), projected.count <= configuration.maxLineLength else { return }
            violations.append(node.name.positionAfterSkippingLeadingTrivia)
        }

        private func isSimpleParameter(_ parameter: FunctionParameterSyntax) -> Bool {
            parameter.attributes.isEmpty && parameter.modifiers.isEmpty && parameter.defaultValue == nil &&
                isSimpleType(parameter.type)
        }

        private func isSimpleType(_ type: TypeSyntax) -> Bool {
            guard let identifier = type.as(IdentifierTypeSyntax.self) else { return false }
            return identifier.genericArgumentClause == nil
        }

        private func projectedLine(_ node: FunctionDeclSyntax) -> String? {
            let start = node.funcKeyword.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = node.signature.endPositionBeforeTrailingTrivia.utf8Offset
            guard start >= 0, end > start, end <= sourceBytes.count else { return nil }
            let newline: (UInt8) -> Bool = { $0 == 10 || $0 == 13 }
            guard sourceBytes[start..<end].contains(where: newline) else { return nil }
            let first = sourceBytes[..<start].lastIndex(where: newline).map { $0 + 1 } ?? 0
            let last = (end..<sourceBytes.count).first(where: { newline(sourceBytes[$0]) }) ?? sourceBytes.count
            guard sourceBytes[first..<start].allSatisfy({ $0 == 32 }) else { return nil }
            let bytes = sourceBytes[first..<last]
            guard !bytes.contains(9), let raw = String(bytes: bytes, encoding: .utf8),
                  !raw.contains("//"), !raw.contains("/*"), !raw.contains("#") else { return nil }
            var projection: [UInt8] = []
            var index = first
            while index < last {
                let byte = sourceBytes[index]
                if newline(byte) {
                    if byte == 13, index + 1 < last, sourceBytes[index + 1] == 10 {
                        index += 1
                    }
                    projection.append(32)
                    index += 1
                    while index < last, sourceBytes[index] == 32 {
                        index += 1
                    }
                } else {
                    projection.append(byte)
                    index += 1
                }
            }
            return String(bytes: projection, encoding: .utf8)
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
