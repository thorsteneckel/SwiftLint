import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct WrappedInitializerIndentationRule: Rule {
    var configuration = WrappedInitializerIndentationConfiguration()

    static let description = RuleDescription(
        identifier: "wrapped_initializer_indentation",
        name: "Wrapped Initializer Indentation",
        description: "Review indentation of a simple wrapped local initializer",
        rationale: """
            This optional, uncalibrated style checks a single local `let` or `var` with a simple name when its
            declaration and `=` share a physical line but the initializer begins on a later line. The expected
            indentation is the leading spaces of the declaration line plus `indentation_width` spaces. The default
            of four is a project-style proposal, not evidence of an adopted formatter configuration.

            This narrow advisory checks simple identifiers, numeric, Boolean and nil literals, and direct unqualified
            calls. A written type annotation may be a simple unqualified name, optionally followed by `?`. It skips
            attributes, multiple bindings, complex types, strings, collections, operators, `try`,
            `await`, macros, closures, conditional compilation and malformed syntax. It does not check properties,
            top-level declarations, later assignments or continuation lines within an initializer. Tabs and uncertain
            trivia gaps are skipped. Valid SwiftLint line commands in the gap use normal directive handling; ordinary,
            invalid, block and documentation comments are conservatively excluded. Syntax is not type-resolved.

            `indentation_width` can overlap general indentation checks, while rules for wrapped arguments address
            a separate boundary. Coordinate any policy with the actual formatter before enabling this rule. It does
            not change code, propose a replacement, or establish complete coverage of another linter's policy.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() {\n    let x = value\n}",
            "func f() {\n    let x =\n        value\n}",
            "let x =\n  value",
            "func f() {\n    let x =\n      // explanation\n      value\n}",
        ]),
        triggeringExamples: #examples([
            "func f() {\n    let x =\n      ↓value\n}",
            "func f() {\n    var x: Int =\n      ↓make()\n}",
        ])
    )
}

private extension WrappedInitializerIndentationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var sourceBytes = Array(file.contents.utf8)

        override func visitPost(_ node: VariableDeclSyntax) {
            guard !node.hasError, node.attributes.isEmpty, node.modifiers.isEmpty,
                  node.bindingSpecifier.tokenKind == .keyword(.let) ||
                    node.bindingSpecifier.tokenKind == .keyword(.var) else { return }
            guard isLocal(node), !hasExcludedAncestor(node),
                  let binding = node.bindings.onlyElement, binding.pattern.is(IdentifierPatternSyntax.self),
                  binding.accessorBlock == nil, isSimpleType(binding.typeAnnotation?.type),
                  let initializer = binding.initializer, isSupported(initializer.value),
                  let first = initializer.value.firstToken(viewMode: .sourceAccurate) else { return }
            check(declaration: node.bindingSpecifier, equal: initializer.equal, first: first)
        }

        private func isLocal(_ node: VariableDeclSyntax) -> Bool {
            guard let item = node.parent?.as(CodeBlockItemSyntax.self),
                  let list = item.parent?.as(CodeBlockItemListSyntax.self),
                  let owner = list.parent else { return false }
            return owner.is(CodeBlockSyntax.self) || owner.is(ClosureExprSyntax.self) ||
                owner.is(SwitchCaseSyntax.self)
        }

        private func isSimpleType(_ type: TypeSyntax?) -> Bool {
            guard let type else { return true }
            let unwrapped = type.as(OptionalTypeSyntax.self)?.wrappedType ?? type
            guard let identifier = unwrapped.as(IdentifierTypeSyntax.self) else { return false }
            return identifier.genericArgumentClause == nil
        }

        private func isSupported(_ value: ExprSyntax) -> Bool {
            guard !containsExcludedSyntax(Syntax(value)) else { return false }
            if value.is(DeclReferenceExprSyntax.self) || value.is(IntegerLiteralExprSyntax.self) ||
                value.is(FloatLiteralExprSyntax.self) || value.is(BooleanLiteralExprSyntax.self) ||
                value.is(NilLiteralExprSyntax.self) {
                return true
            }
            guard let call = value.as(FunctionCallExprSyntax.self) else { return false }
            return call.calledExpression.is(DeclReferenceExprSyntax.self) && call.trailingClosure == nil &&
                call.additionalTrailingClosures.isEmpty
        }

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            if node.is(StringLiteralExprSyntax.self) || node.is(RegexLiteralExprSyntax.self) ||
                node.is(ArrayExprSyntax.self) || node.is(DictionaryExprSyntax.self) ||
                node.is(SequenceExprSyntax.self) || node.is(PrefixOperatorExprSyntax.self) ||
                node.is(PostfixOperatorExprSyntax.self) || node.is(TryExprSyntax.self) ||
                node.is(AwaitExprSyntax.self) || node.is(ClosureExprSyntax.self) ||
                node.is(MacroExpansionExprSyntax.self) || node.is(MacroExpansionDeclSyntax.self) ||
                node.is(IfConfigDeclSyntax.self) || node.is(AttributeSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsExcludedSyntax($0) }
        }

        private func check(declaration: TokenSyntax, equal: TokenSyntax, first: TokenSyntax) {
            guard declaration.presence == .present, equal.presence == .present, first.presence == .present,
                  equal.nextToken(viewMode: .sourceAccurate)?.id == first.id else { return }
            let start = declaration.positionAfterSkippingLeadingTrivia.utf8Offset
            let equals = equal.positionAfterSkippingLeadingTrivia.utf8Offset
            let afterEquals = equal.endPositionBeforeTrailingTrivia.utf8Offset
            let element = first.positionAfterSkippingLeadingTrivia.utf8Offset
            guard start >= 0, start <= equals, equals <= afterEquals, afterEquals <= element,
                  element <= sourceBytes.count else { return }
            let newline: (UInt8) -> Bool = { $0 == 10 || $0 == 13 }
            guard !sourceBytes[start..<equals].contains(where: newline) else { return }
            let gap = equal.trailingTrivia + first.leadingTrivia
            guard gap.sourceLength.utf8Length == element - afterEquals,
                  gap.contains(where: \.isNewline), gap.allSatisfy(isAllowedGapPiece) else { return }
            let declarationLine = sourceBytes[..<start].lastIndex(where: newline).map { $0 + 1 } ?? 0
            let elementLine = sourceBytes[..<element].lastIndex(where: newline).map { $0 + 1 } ?? 0
            let prefix = sourceBytes[declarationLine..<start]
            let indent = sourceBytes[elementLine..<element]
            guard prefix.allSatisfy({ $0 == 32 }), indent.allSatisfy({ $0 == 32 }) else { return }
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
