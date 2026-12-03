import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(explicitRewriter: true, optIn: true)
struct UntypedErrorInCatchRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "untyped_error_in_catch",
        name: "Untyped Error in Catch",
        description: "Catch statements should not declare error variables without type casting",
        rationale: """
            This rule reports untyped catch bindings. Automatic correction is limited to immutable `let error`
            bindings when the implicit `error` binding can be used without removing comments or line breaks.
            No tokens or comments may follow the opening brace on its line. Macro expansions and attributed
            contexts are skipped, as are files containing `#column`. Other reported bindings require manual review.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            do {
              try foo()
            } catch {}
            """,
            """
            do {
              try foo()
            } catch Error.invalidOperation {
            } catch {}
            """,
            """
            do {
              try foo()
            } catch let error as MyError {
            } catch {}
            """,
            """
            do {
              try foo()
            } catch var error as MyError {
            } catch {}
            """,
            """
            do {
                try something()
            } catch let e where e.code == .fileError {
                // can be ignored
            } catch {
                print(error)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            do {
              try foo()
            } ↓catch var error {}
            """,
            """
            do {
              try foo()
            } ↓catch let error {}
            """,
            """
            do {
              try foo()
            } ↓catch let someError {}
            """,
            """
            do {
              try foo()
            } ↓catch var someError {}
            """,
            """
            do {
              try foo()
            } ↓catch let e {}
            """,
            """
            do {
              try foo()
            } ↓catch(let error) {}
            """,
            """
            do {
              try foo()
            } ↓catch (let error) {}
            """,
        ]),
        corrections: #corrections([
            "do {\n    try foo()\n} ↓catch let error {\n    print(error)\n}":
                "do {\n    try foo()\n} catch {\n    print(error)\n}",
            "do {\n    try foo()\n} ↓catch(let error) {\n    print(error)\n}":
                "do {\n    try foo()\n} catch {\n    print(error)\n}",
            "do {\n    try foo()\n} ↓catch (let error) {\n    print(error)\n}":
                "do {\n    try foo()\n} catch {\n    print(error)\n}",
        ]))
}

private extension CatchItemSyntax {
    var isIdentifierPattern: Bool {
        identifierBinding?.pattern.is(IdentifierPatternSyntax.self) == true
    }

    var isSafeToRemove: Bool {
        guard let binding = identifierBinding,
              binding.bindingSpecifier.tokenKind == .keyword(.let),
              let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              identifier.presence == .present, identifier.tokenKind == .identifier("error") else {
            return false
        }
        return true
    }

    private var identifierBinding: ValueBindingPatternSyntax? {
        guard whereClause == nil else {
            return nil
        }

        if let pattern = pattern?.as(ValueBindingPatternSyntax.self) {
            return pattern
        }

        if let pattern = pattern?.as(ExpressionPatternSyntax.self),
           let tupleExpr = pattern.expression.as(TupleExprSyntax.self),
           let tupleElement = tupleExpr.elements.onlyElement,
           let unresolvedPattern = tupleElement.expression.as(PatternExprSyntax.self),
           let valueBindingPattern = unresolvedPattern.pattern.as(ValueBindingPatternSyntax.self) {
            return valueBindingPattern
        }

        return nil
    }
}

private extension UntypedErrorInCatchRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: CatchClauseSyntax) {
            guard let item = node.catchItems.onlyElement, item.isIdentifierPattern else {
                return
            }
            violations.append(node.catchKeyword.positionAfterSkippingLeadingTrivia)
        }
    }

    final class Rewriter: ViolationsSyntaxRewriter<ConfigurationType> {
        // A column literal elsewhere in the file may observe a changed source location.
        private lazy var containsColumnLiteral = file.contents.contains("#column")

        // Disabled regions can end inside a subtree, so inspect each catch independently.
        override func visitAny(_: Syntax) -> Syntax? {
            nil
        }

        override func visit(_ node: CatchClauseSyntax) -> CatchClauseSyntax {
            guard !isDisabled(atStartPositionOf: node),
                  !node.hasError, let item = node.catchItems.onlyElement, item.isSafeToRemove,
                  !containsColumnLiteral, !hasExcludedAncestor(node),
                  node.catchKeyword.trailingTrivia.allSatisfy(\.isHorizontalWhitespace),
                  !node.catchItems.tokens(viewMode: .sourceAccurate).contains(where: { token in
                      !token.leadingTrivia.allSatisfy(\.isHorizontalWhitespace) ||
                          !token.trailingTrivia.allSatisfy(\.isHorizontalWhitespace)
                  }), node.body.leftBrace.leadingTrivia.allSatisfy(\.isHorizontalWhitespace),
                  bodyStartsOnNextLine(node) else {
                return super.visit(node)
            }
            // Visit nested catches before shortening this header so disable regions use original positions.
            let rewritten = super.visit(node)
            numberOfCorrections += 1
            return rewritten
                .with(\.catchKeyword, rewritten.catchKeyword.with(\.trailingTrivia, .spaces(1)))
                .with(\.catchItems, CatchItemListSyntax([]))
                .with(\.body, rewritten.body.with(\.leftBrace, rewritten.body.leftBrace.with(\.leadingTrivia, [])))
        }

        private func bodyStartsOnNextLine(_ node: CatchClauseSyntax) -> Bool {
            // A same-line call may use an externally defined default argument containing `#column`.
            let brace = node.body.leftBrace
            guard let next = brace.nextToken(viewMode: .sourceAccurate) else { return false }
            let trivia = brace.trailingTrivia + next.leadingTrivia
            for byte in trivia.description.utf8 {
                if byte == 10 || byte == 13 {
                    return true
                }
                if byte != 32 && byte != 9 {
                    return false
                }
            }
            return false
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
