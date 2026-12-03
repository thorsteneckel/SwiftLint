import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct FirstMultilineElementIndentationRule: Rule {
    var configuration = FirstMultilineElementIndentationConfiguration()

    static let description = RuleDescription(
        identifier: "first_multiline_element_indentation",
        name: "First Multiline Element Indentation",
        description: "Review indentation of the first wrapped parameter or argument",
        rationale: """
            This optional, uncalibrated style checks the first function or initializer parameter and the first call
            argument when it begins on a later physical line than its opening parenthesis. The expected indentation
            is the leading spaces on the physical line containing that parenthesis plus `indentation_width` spaces.
            The default of four is a project-style proposal, not evidence of a particular formatter configuration.
            `check_parameters` and `check_arguments` independently enable the two checks.

            This narrow convention skips tabs in measured indentation, malformed syntax, conditional-compilation,
            macro and attribute argument contexts, and gaps containing ordinary or invalid comments. Valid SwiftLint
            line commands in the gap use normal directive handling; other comment forms are not treated as commands.
            Compiler directives and uncertain token gaps are skipped. The rule only checks first elements, leaves
            later alignment to `vertical_parameter_alignment` and `vertical_parameter_alignment_on_call`, and can
            overlap general `indentation_width` checks. A formatter or project may use a different continuation
            convention. Coordinate settings before enabling this advisory; no automatic correction is provided.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f(a: Int) {}",
            "func f(\n    a: Int\n) {}",
            "foo(\n    value\n)",
            "foo(\n    // explanation\n  value\n)",
            "#example(foo(\n  value\n))",
        ]),
        triggeringExamples: #examples([
            "func f(\n  ↓a: Int\n) {}",
            "foo(\n  ↓value\n)",
        ])
    )
}

private extension FirstMultilineElementIndentationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var sourceBytes = Array(file.contents.utf8)

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard configuration.checkParameters, !node.hasError, !hasExcludedAncestor(node),
                  let first = node.signature.parameterClause.parameters.first else { return }
            check(opening: node.signature.parameterClause.leftParen, first: first.firstToken(viewMode: .sourceAccurate))
        }

        override func visitPost(_ node: InitializerDeclSyntax) {
            guard configuration.checkParameters, !node.hasError, !hasExcludedAncestor(node),
                  let first = node.signature.parameterClause.parameters.first else { return }
            check(opening: node.signature.parameterClause.leftParen, first: first.firstToken(viewMode: .sourceAccurate))
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard configuration.checkArguments, !node.hasError, !hasExcludedAncestor(node),
                  let opening = node.leftParen, let first = node.arguments.first else { return }
            check(opening: opening, first: first.firstToken(viewMode: .sourceAccurate))
        }

        private func check(opening: TokenSyntax, first: TokenSyntax?) {
            guard opening.presence == .present, let first, first.presence == .present,
                  opening.nextToken(viewMode: .sourceAccurate)?.id == first.id else { return }
            let start = opening.positionAfterSkippingLeadingTrivia.utf8Offset
            let afterOpening = opening.endPositionBeforeTrailingTrivia.utf8Offset
            let element = first.positionAfterSkippingLeadingTrivia.utf8Offset
            guard start >= 0, afterOpening <= element, element <= sourceBytes.count else { return }
            let gap = opening.trailingTrivia + first.leadingTrivia
            guard gap.sourceLength.utf8Length == element - afterOpening,
                  gap.contains(where: \.isNewline), gap.allSatisfy(isAllowedGapPiece) else { return }
            let newline: (UInt8) -> Bool = { $0 == 10 || $0 == 13 }
            let openingLine = sourceBytes[..<start].lastIndex(where: newline).map { $0 + 1 } ?? 0
            let elementLine = sourceBytes[..<element].lastIndex(where: newline).map { $0 + 1 } ?? 0
            let prefix = sourceBytes[openingLine..<start].prefix { $0 == 32 || $0 == 9 }
            let indent = sourceBytes[elementLine..<element]
            guard !prefix.contains(9), indent.allSatisfy({ $0 == 32 }) else { return }
            if indent.count < prefix.count || indent.count - prefix.count != configuration.indentationWidth {
                violations.append(first.positionAfterSkippingLeadingTrivia)
            }
        }

        private func isAllowedGapPiece(_ piece: TriviaPiece) -> Bool {
            switch piece {
            case .spaces, .newlines, .carriageReturns, .carriageReturnLineFeeds:
                return true
            case let .lineComment(comment):
                guard let start = comment.range(of: "swiftlint:")?.lowerBound else { return false }
                let command = Command(commandString: String(comment[start...]), line: 1, range: 0..<0)
                return command.action != .invalid && command.modifier != .invalid && !command.ruleIdentifiers.isEmpty
            default:
                return false
            }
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
