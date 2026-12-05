import SwiftLintCore
import SwiftSyntax

struct TypedErrorExpectationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "typed_error_expectation",
        name: "Typed Error Expectation",
        description: "Check the declared error type or expected case when testing a public typed-throws API",
        rationale: """
            An assertion that accepts any error can overlook the wrong case. A public throws(Failure)
            signature identifies a concrete contract for the test. Check that error type or the expected
            case, using a predicate for associated values. An open throws contract, specific expectation,
            error handler, inspected result, or throwing preparation stays outside this rule.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Testing
            public struct Failure: Error {}
            public func parse() throws {}
            func test() { #expect(throws: (any Error).self) { try parse() } }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Testing
            public enum Failure: Error { case invalid }
            public func parse() throws(Failure) { throw .invalid }
            func test() { #↓expect(throws: (any Error).self) { try parse() } }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.sites.compactMap { site in
            guard site.matchesFramework(path: path, arguments: compilerArguments),
                  site.hasPlainInputs(file: file, path: path, arguments: compilerArguments),
                  let error = site.concreteError(file: file, path: path, arguments: compilerArguments)
            else { return nil }
            let reason = "Check `\(error)` or its expected case in this error assertion"
            let location = Location(file: file, position: site.assertion.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [ErrorAssertionSite]()

        override func visitPost(_ node: MacroExpansionExprSyntax) {
            guard let site = ErrorAssertionSite(expectation: node) else { return }
            sites.append(site)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.expectationName, name.text == "XCTAssertThrowsError",
                  node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty,
                  let argument = node.arguments.onlyElement, argument.label == nil,
                  let site = ErrorAssertionSite(assertion: name, error: nil, expression: argument.expression)
            else { return }
            sites.append(site)
        }
    }
}
