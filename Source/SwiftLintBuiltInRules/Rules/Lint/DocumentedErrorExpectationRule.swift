import Foundation
import SwiftLintCore
import SwiftSyntax

struct DocumentedErrorExpectationRule: AnalyzerRule {
    var configuration = DocumentedErrorExpectationConfiguration()

    static let description = RuleDescription(
        identifier: "documented_error_expectation",
        name: "Documented Error Expectation",
        description: "Check the expected error when asserting a documented public operation's failure",
        rationale: """
            List public operations with a documented error type or value under `documented_operations`.
            Use a module-qualified declaration path such as `API.Reader.read(_:)` when the contract applies to
            all overloads with those labels, or the compiler's precise symbol identifier for a single overload.
            Leave operations whose tests intentionally accept any error outside the configured profile.

            For the selected operation, use a specific Swift Testing expectation or inspect the error in
            XCTest. An empty handler, a discarded error or printing the error alone does not validate it.
            The rule preserves other handlers, specific expectations and error results inspected by the caller.
            The typed_error_expectation analyzer covers bare assertions on concrete public typed-throws APIs.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard configuration.documentedOperations.isNotEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            let site = candidate.site
            guard site.matchesFramework(path: path, arguments: compilerArguments),
                  site.hasPlainInputs(file: file, path: path, arguments: compilerArguments),
                  let (symbol, _) = site.publicOperation(file: file, path: path, arguments: compilerArguments),
                  configuration.documentedOperations.contains(symbol.preciseIdentifier) ||
                    configuration.documentedOperations.contains(symbol.components.joined(separator: ".")),
                  candidate.isUnchecked(file: file, path: path, arguments: compilerArguments) else { return nil }
            let name = symbol.components.joined(separator: ".")
            let reason = "Check the documented error type or value from `\(name)`"
            let location = Location(file: file, position: site.assertion.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: MacroExpansionExprSyntax) {
            guard let site = ErrorAssertionSite(expectation: node) else { return }
            candidates.append(Candidate(site: site, handler: nil, coveredWhenTyped: true))
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.expectationName, name.text == "XCTAssertThrowsError",
                  node.additionalTrailingClosures.isEmpty, let first = node.arguments.first, first.label == nil,
                  let site = ErrorAssertionSite(assertion: name, error: nil, expression: first.expression)
            else { return }
            let tail = node.arguments.dropFirst()
            let handler = node.trailingClosure ?? tail.last?.expression.as(ClosureExprSyntax.self)
            // A second unlabeled value may be an assertion message. A named handler passed as a function is opaque.
            if handler == nil, tail.contains(where: {
                $0.label == nil && !$0.expression.is(StringLiteralExprSyntax.self)
            }) {
                return
            }
            candidates.append(Candidate(site: site, handler: handler, coveredWhenTyped: tail.isEmpty && handler == nil))
        }
    }

    private struct Candidate {
        let site: ErrorAssertionSite
        let handler: ClosureExprSyntax?
        let coveredWhenTyped: Bool

        func isUnchecked(file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            guard let handler else {
                return !coveredWhenTyped || site.concreteError(file: file, path: path, arguments: arguments) == nil
            }
            if handler.statements.isEmpty {
                return true
            }
            guard let name = parameter(of: handler), let item = handler.statements.onlyElement,
                  let expression = item.item.as(ExprSyntax.self) else { return false }
            if let assignment = expression.as(SequenceExprSyntax.self), assignment.elements.count == 3 {
                let expressions = Array(assignment.elements)
                return expressions[0].is(DiscardAssignmentExprSyntax.self) &&
                    expressions[1].is(AssignmentExprSyntax.self) && expressions[2].trimmedDescription == name
            }
            guard let printCall = expression.as(FunctionCallExprSyntax.self), let printer = printCall.expectationName,
                  printer.text == "print", printCall.trailingClosure == nil, let arg = printCall.arguments.onlyElement,
                  arg.label == nil, arg.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == name
            else { return false }
            return printer.refersToStandardLibrarySymbol(named: "print(_:separator:terminator:)", in: path,
                                                         compilerArguments: arguments)
        }

        private func parameter(of closure: ClosureExprSyntax) -> String? {
            guard let signature = closure.signature else { return "$0" }
            let names = signature.parameterClause?.as(ClosureShorthandParameterListSyntax.self)
            return names?.onlyElement?.name.text
        }
    }
}
