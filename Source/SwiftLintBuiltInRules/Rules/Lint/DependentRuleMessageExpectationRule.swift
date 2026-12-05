import Foundation
import SwiftLintCore
import SwiftSyntax

struct DependentRuleMessageExpectationRule: AnalyzerRule {
    var configuration = DependentRuleMessageExpectationConfiguration()

    static let description = RuleDescription(
        identifier: "dependent_rule_message_expectation",
        name: "Dependent Rule Message Expectation",
        description: "Compare diagnostic text with an expectation independent of the production message",
        rationale: """
            When a test promises specific wording, reading the expected string from the same rule lets
            a wording change update both sides at once. List the production declarations that provide
            this text under `fixed_message_sources`, for example MyRules.Sample.message. For the default
            rule reason, list the rule's metadata declaration, for example MyRules.Sample.description.

            The analyzer checks Swift Testing and XCTest comparisons with a StyleViolation's reason or
            ruleDescription. When wording can change freely, assert the stable identifier, count or
            location instead. Leave messages whose relationship to metadata is under test unconfigured.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.fixedMessageSources.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let context = Context(path: path, arguments: compilerArguments, constants: visitor.constants,
                              sources: configuration.fixedMessageSources)
        return visitor.assertions.compactMap { assertion in
            guard context.isTestAssertion(assertion) else { return nil }
            for (actual, expected) in [(assertion.left, assertion.right), (assertion.right, assertion.left)]
            where context.readsDiagnostic(actual) && context.readsProductionMessage(expected) {
                let location = Location(file: file, position: expected.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
            return nil
        }
    }

    private struct Assertion {
        let function: TokenSyntax
        let comparison: TokenSyntax?
        let left: ExprSyntax
        let right: ExprSyntax
    }

    private struct Context {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants
        let sources: Set<String>

        func isTestAssertion(_ assertion: Assertion) -> Bool {
            let name = assertion.function.text
            if let comparison = assertion.comparison {
                guard let operation = symbol(comparison), operation.count == 3, operation.first == "Swift",
                      ["Optional", "String", "StringProtocol"].contains(operation[1]), operation.last == "==(_:_:)"
                else { return false }
                return symbol(assertion.function) == ["Testing", name + "(_:_:sourceLocation:)"]
            }
            return symbol(assertion.function) == ["XCTest", "XCTAssertEqual(_:_:_:file:line:)"]
        }

        func readsDiagnostic(_ expression: ExprSyntax) -> Bool {
            aliases(of: expression).contains { value in
                guard let field = value.as(MemberAccessExprSyntax.self)?.declName.baseName,
                      ["reason", "ruleDescription"].contains(field.text) else { return false }
                return symbol(field) == ["SwiftLintCore", "StyleViolation", field.text]
            }
        }

        func readsProductionMessage(_ expression: ExprSyntax) -> Bool {
            aliases(of: expression).contains { value in
                guard let name = value.lastToken(viewMode: .sourceAccurate), let selected = symbol(name)
                else { return false }
                if sources.contains(selected.joined(separator: ".")) {
                    return true
                }
                guard selected == ["SwiftLintCore", "RuleDescription", "description"],
                      let base = value.as(MemberAccessExprSyntax.self)?.base else { return false }
                return aliases(of: base).contains { metadata in
                    guard let token = metadata.lastToken(viewMode: .sourceAccurate), let metadataPath = symbol(token)
                    else { return false }
                    return sources.contains(metadataPath.joined(separator: "."))
                }
            }
        }

        private func aliases(of expression: ExprSyntax) -> [ExprSyntax] {
            var values = [expression]
            var seen = Set<Int>()
            var current = expression
            while let name = current.as(DeclReferenceExprSyntax.self)?.baseName,
                  let binding = constants.initializer(for: name, in: path, arguments: arguments),
                  seen.insert(binding.offset).inserted {
                current = binding.expression
                values.append(current)
            }
            return values
        }

        private func symbol(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var assertions = [Assertion]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: MacroExpansionExprSyntax) {
            guard ["expect", "require"].contains(node.macroName.text), let condition = node.arguments.first,
                  condition.label == nil, let test = condition.expression.as(InfixOperatorExprSyntax.self),
                  let token = test.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "=="
            else { return }
            assertions.append(Assertion(function: node.macroName, comparison: token,
                                        left: test.leftOperand, right: test.rightOperand))
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.calledExpression.lastToken(viewMode: .sourceAccurate),
                  name.text == "XCTAssertEqual", node.arguments.count >= 2 else { return }
            let values = Array(node.arguments.prefix(2))
            guard values.allSatisfy({ $0.label == nil }) else { return }
            assertions.append(Assertion(function: name, comparison: nil,
                                        left: values[0].expression, right: values[1].expression))
        }
    }
}
