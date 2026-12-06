import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(explicitRewriter: true)
struct RedundantVoidReturnRule: Rule {
    var configuration = RedundantVoidReturnConfiguration()

    static let description = RuleDescription(
        identifier: "redundant_void_return",
        name: "Redundant Void Return",
        description: "Returning Void in a function declaration is redundant",
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func foo() {}",
            "func foo() -> Int {}",
            "func foo() -> Int -> Void {}",
            "func foo() -> VoidResponse",
            "let foo: (Int) -> Void",
            "func foo() -> Int -> () {}",
            "let foo: (Int) -> ()",
            "func foo() -> ()?",
            "func foo() -> ()!",
            "func foo() -> Void?",
            "func foo() -> Void!",
            """
            struct A {
                subscript(key: String) {
                    print(key)
                }
            }
            """,
            """
            doSomething { arg -> Void in
                print(arg)
            }
            """.asExample(configuration: ["include_closures": false]),
        ]),
        triggeringExamples: #examples([
            "func foo()↓ -> Void {}",
            """
            protocol Foo {
              func foo()↓ -> Void
            }
            """,
            "func foo()↓ -> () {}",
            "func foo()↓ -> ( ) {}",
            """
            protocol Foo {
              func foo()↓ -> ()
            }
            """,
            """
            doSomething { arg↓ -> () in
                print(arg)
            }
            """,
            """
            doSomething { arg↓ -> Void in
                print(arg)
            }
            """,
        ]),
        corrections: #corrections([
            "func foo()↓ -> Void {}": "func foo() {}",
            "protocol Foo {\n func foo()↓ -> Void\n}": "protocol Foo {\n func foo()\n}",
            "func foo()↓ -> () {}": "func foo() {}",
            "protocol Foo {\n func foo()↓ -> ()\n}": "protocol Foo {\n func foo()\n}",
            "protocol Foo {\n    #if true\n    func foo()↓ -> Void\n    #endif\n}":
                "protocol Foo {\n    #if true\n    func foo()\n    #endif\n}",
        ])
    )
}

private extension RedundantVoidReturnRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ReturnClauseSyntax) {
            if !configuration.includeClosures, node.parent?.is(ClosureSignatureSyntax.self) == true {
                return
            }

            if node.containsRedundantVoidViolation,
               let tokenBeforeOutput = node.previousToken(viewMode: .sourceAccurate) {
                violations.append(tokenBeforeOutput.endPositionBeforeTrailingTrivia)
            }
        }
    }

    final class Rewriter: ViolationsSyntaxRewriter<ConfigurationType> {
        private lazy var originalDisabledRegions = file.regions().filter {
            $0.areRulesDisabled(ruleIDs: RedundantVoidReturnRule.description.allIdentifiers)
        }

        override func visitAny(_ node: Syntax) -> Syntax? {
            if node.is(SourceFileSyntax.self) ||
                (node.is(CodeBlockItemListSyntax.self) && node.parent?.is(SourceFileSyntax.self) == true) {
                return nil
            }
            return super.visitAny(node)
        }

        private func canRemove(_ output: ReturnClauseSyntax) -> Bool {
            guard let previous = output.previousToken(viewMode: .sourceAccurate),
                  !previous.trailingTrivia.containsComments,
                  !output.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
                  }) else {
                return false
            }
            let start = Location(file: file, position: previous.endPositionBeforeTrailingTrivia)
            let end = Location(file: file, position: output.endPosition)
            guard start.line != nil, start.character != nil, end.line != nil, end.character != nil else { return false }
            return !originalDisabledRegions.contains { $0.start < end && $0.end >= start }
        }

        override func visit(_ node: ClosureSignatureSyntax) -> ClosureSignatureSyntax {
            guard configuration.includeClosures,
                  let output = node.returnClause,
                  output.containsRedundantVoidViolation,
                  canRemove(output)
            else {
                return super.visit(node)
            }
            numberOfCorrections += 1
            return super.visit(node.with(\.returnClause, nil).removingTrailingSpaceIfNeeded())
        }

        override func visit(_ node: FunctionSignatureSyntax) -> FunctionSignatureSyntax {
            guard let output = node.returnClause,
                  output.containsRedundantVoidViolation,
                  canRemove(output)
            else {
                return super.visit(node)
            }
            numberOfCorrections += 1
            return super.visit(node.with(\.returnClause, nil).removingTrailingSpaceIfNeeded())
        }
    }
}

private extension ReturnClauseSyntax {
    var containsRedundantVoidViolation: Bool {
        if parent?.is(FunctionTypeSyntax.self) == true {
            return false
        }
        if let simpleReturnType = type.as(IdentifierTypeSyntax.self) {
            return simpleReturnType.typeName == "Void"
        }
        if let tupleReturnType = type.as(TupleTypeSyntax.self) {
            return tupleReturnType.elements.isEmpty
        }
        return false
    }
}

private extension SyntaxProtocol {
    /// `withOutput(nil)` adds a `.spaces(1)` trailing trivia, but we don't always want it.
    func removingTrailingSpaceIfNeeded() -> Self {
        guard
            let nextToken = nextToken(viewMode: .sourceAccurate),
            nextToken.leadingTrivia.containsNewlines()
        else {
            return self
        }

        return with(
            \.trailingTrivia,
            Trivia(pieces: trailingTrivia.dropFirst())
        )
    }
}
