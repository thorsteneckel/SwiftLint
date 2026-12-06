import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct OperatorLinebreakRule: Rule {
    var configuration = OperatorLinebreakConfiguration()

    static let description = RuleDescription(
        identifier: "operator_linebreak",
        name: "Operator Line Break",
        description: "Use the configured line-break placement around binary and assignment operators",
        rationale: """
            This optional style policy checks the physical lines around written Swift binary operators and the
            assignment and initializer `=`, plus the written standard compound-assignment operators such as `+=`.
            Configure `binary_operator_position` and
            `assignment_operator_position` independently as `leading` or `trailing`. For `leading`, an operator
            in a multiline gap must share a line with its following token; for `trailing`, it must share a line
            with its preceding token. An operator alone on a line violates either choice. The proposed defaults
            are `leading` for binary operators and `trailing` for assignment and initializer operators; select
            the project's actual formatter convention before enabling this rule.

            The check uses syntactic operator tokens, not text in strings or comments. It leaves prefix and postfix
            operators, ternary `?` and `:`, type aliases and cast keywords outside its scope. It includes custom
            binary operators, conditional-compilation branches and written expressions in macro arguments without
            resolving their semantics. The assignment setting uses a fixed list of standard compound operator
            spellings; an unrecognized custom operator is governed by the binary setting even if its precedence
            group has assignment behavior. The position check only considers an existing break adjacent to the
            operator; by itself, it does not require a break after `=` for a long line or an initializer that wraps
            farther to the right.
            Newlines in comments count as physical line breaks. It does not move tokens or claim that moving an
            operator would preserve Swift parsing or behavior. An optional positive `long_assignment_line_length`
            enables a separate advisory when a supported assignment and its right-hand side begin on the same
            physical line whose character count exceeds the configured width. No width is assumed by default;
            this option requires trailing assignment position. Only plain `=` in single simple-name bindings with
            an optional simple type annotation and direct simple-name assignment statements with simple literal,
            identifier or unqualified
            call values is considered; compound assignments are excluded from this width check. Strings, macros,
            attributes, comments in the assignment, complex targets or values, and malformed affected declarations
            or expressions are excluded. The whole physical line is counted, including indentation and
            other code; a break after `=` does not guarantee that either resulting line will fit. This advisory
            can overlap `line_length`, whose exclusions are independent. Coordinate with
            `operator_usage_whitespace` and any formatter. The policy is a Swift-specific style, not complete
            parity with other linters' operator-specific overrides.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let value = first + second",
            "let value = first\n  + second",
            "let value =\n  first",
            "total +=\n  value",
            "let value = first +\n  second".asExample(configuration: ["binary_operator_position": "trailing"]),
            "let value\n  = first".asExample(configuration: ["assignment_operator_position": "leading"]),
        ]),
        triggeringExamples: #examples([
            "let value = first ↓+\n  second",
            "let value\n  ↓= first",
            "total\n  ↓+= value",
            "let value = first\n  ↓+ second".asExample(configuration: ["binary_operator_position": "trailing"]),
            "let value ↓=\n  first".asExample(configuration: ["assignment_operator_position": "leading"]),
            "let value: Int ↓= item".asExample(configuration: ["long_assignment_line_length": 10]),
        ])
    )
}

private extension OperatorLinebreakRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var sourceLines = locationConverter.sourceLines
        private var lineLengths: [Int: Int] = [:]
        private var reportedOperatorPositions: Set<AbsolutePosition> = []

        private static let compoundAssignmentOperators: Set<String> = [
            "*=",
            "&*=",
            "/=",
            "%=",
            "+=",
            "&+=",
            "-=",
            "&-=",
            "<<=",
            "&<<=",
            ">>=",
            "&>>=",
            "&=",
            "^=",
            "|=",
        ]

        override func visitPost(_ node: BinaryOperatorExprSyntax) {
            guard !node.hasError, node.parent?.hasError == false else { return }
            let position = Self.compoundAssignmentOperators.contains(node.operator.text)
                ? configuration.assignmentOperatorPosition : configuration.binaryOperatorPosition
            check(node.operator, position: position)
        }

        override func visitPost(_ node: AssignmentExprSyntax) {
            guard !node.hasError, node.parent?.hasError == false else { return }
            check(node.equal, position: configuration.assignmentOperatorPosition)
        }

        override func visitPost(_ node: InitializerClauseSyntax) {
            guard !node.hasError else { return }
            check(node.equal, position: configuration.assignmentOperatorPosition)
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard configuration.longAssignmentLineLength != nil, !node.hasError, node.attributes.isEmpty,
                  node.modifiers.isEmpty, let binding = node.bindings.onlyElement,
                  binding.pattern.is(IdentifierPatternSyntax.self), isSimpleType(binding.typeAnnotation?.type),
                  binding.accessorBlock == nil, let initializer = binding.initializer,
                  isSimpleValue(initializer.value), !hasExcludedAncestor(node), !hasInternalComment(node),
                  let value = initializer.value.firstToken(viewMode: .sourceAccurate) else { return }
            checkLongAssignment(initializer.equal, value: value)
        }

        override func visitPost(_ node: SequenceExprSyntax) {
            guard configuration.longAssignmentLineLength != nil, !node.hasError,
                  node.parent?.is(CodeBlockItemSyntax.self) == true, node.elements.count == 3,
                  !hasExcludedAncestor(node), !hasInternalComment(node) else { return }
            let elements = Array(node.elements)
            guard elements[0].is(DeclReferenceExprSyntax.self),
                  let assignment = elements[1].as(AssignmentExprSyntax.self),
                  isSimpleValue(elements[2]), let value = elements[2].firstToken(viewMode: .sourceAccurate) else {
                return
            }
            checkLongAssignment(assignment.equal, value: value)
        }

        private func isSimpleType(_ type: TypeSyntax?) -> Bool {
            guard let type else { return true }
            guard let identifier = type.as(IdentifierTypeSyntax.self) else { return false }
            return identifier.genericArgumentClause == nil
        }

        private func isSimpleValue(_ value: ExprSyntax) -> Bool {
            if value.is(DeclReferenceExprSyntax.self) || value.is(IntegerLiteralExprSyntax.self) ||
                value.is(FloatLiteralExprSyntax.self) || value.is(BooleanLiteralExprSyntax.self) ||
                value.is(NilLiteralExprSyntax.self) {
                return true
            }
            guard let call = value.as(FunctionCallExprSyntax.self),
                  call.calledExpression.is(DeclReferenceExprSyntax.self), call.trailingClosure == nil,
                  call.additionalTrailingClosures.isEmpty else { return false }
            return call.arguments.allSatisfy { argument in
                let expression = argument.expression
                return expression.is(DeclReferenceExprSyntax.self) || expression.is(IntegerLiteralExprSyntax.self) ||
                    expression.is(FloatLiteralExprSyntax.self) || expression.is(BooleanLiteralExprSyntax.self) ||
                    expression.is(NilLiteralExprSyntax.self)
            }
        }

        private func hasInternalComment(_ node: some SyntaxProtocol) -> Bool {
            guard let first = node.firstToken(viewMode: .sourceAccurate) else { return true }
            return node.tokens(viewMode: .sourceAccurate).contains { token in
                (token.id != first.id && token.leadingTrivia.containsComments) || token.trailingTrivia.containsComments
            }
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }

        private func checkLongAssignment(_ equal: TokenSyntax, value: TokenSyntax) {
            guard let limit = configuration.longAssignmentLineLength, equal.presence == .present,
                  value.presence == .present, equal.nextToken(viewMode: .sourceAccurate)?.id == value.id else { return }
            let line = locationConverter.location(for: equal.positionAfterSkippingLeadingTrivia).line
            guard line == locationConverter.location(for: value.positionAfterSkippingLeadingTrivia).line,
                  line > 0, line <= sourceLines.count else { return }
            let content = sourceLines[line - 1]
            let endsInLineBreak = content.hasSuffix("\r\n") || content.hasSuffix("\n") || content.hasSuffix("\r")
            let length = lineLengths[line] ?? (endsInLineBreak ? content.dropLast().count : content.count)
            lineLengths[line] = length
            let position = equal.positionAfterSkippingLeadingTrivia
            guard length > limit, !reportedOperatorPositions.contains(position) else { return }
            violations.append(position)
        }

        private func check(_ operation: TokenSyntax, position: OperatorLinebreakConfiguration.Position) {
            guard operation.presence == .present,
                  let previous = operation.previousToken(viewMode: .sourceAccurate),
                  let next = operation.nextToken(viewMode: .sourceAccurate),
                  previous.presence == .present, next.presence == .present else { return }
            let beforeLine = locationConverter.location(for: previous.endPositionBeforeTrailingTrivia).line
            let operatorLine = locationConverter.location(for: operation.positionAfterSkippingLeadingTrivia).line
            let afterLine = locationConverter.location(for: next.positionAfterSkippingLeadingTrivia).line
            guard beforeLine != afterLine else { return }
            let violation = switch position {
            case .leading: operatorLine != afterLine
            case .trailing: operatorLine != beforeLine
            }
            if violation {
                let operationPosition = operation.positionAfterSkippingLeadingTrivia
                reportedOperatorPositions.insert(operationPosition)
                violations.append(operationPosition)
            }
        }
    }
}
