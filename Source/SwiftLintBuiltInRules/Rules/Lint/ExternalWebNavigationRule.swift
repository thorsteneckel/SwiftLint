import SwiftLintCore
import SwiftSyntax

struct ExternalWebNavigationRule: AnalyzerRule {
    var configuration = ExternalWebNavigationConfiguration()

    static let description = RuleDescription(
        identifier: "external_web_navigation",
        name: "External Web Navigation",
        description: "Reject external script navigation when the configured WebKit policy requires it",
        rationale: """
            Register decision-method USRs in restricted_decider_usrs only for web views handling external
            actions under a policy that forbids script navigation. The analyzer follows a canonical script
            scheme through the real action's request URL, direct scheme tests and finite literal allowlists.
            It reports a reachable allow decision in WKNavigationDelegate or WebPage.NavigationDeciding.
            Other views can intentionally permit script navigation. Unknown application helpers, response
            callbacks and asynchronously transferred completion handlers require separate review.

            For the example delegate named `Fixture` in module `main`, use this `.swiftlint.yml`.
            For another target, use the implementation's SourceKit USR (`key.usr`).

            ```yaml
            analyzer_rules:
              - external_web_navigation
            external_web_navigation:
              restricted_decider_usrs:
                - 'c:@M@main@objc(cs)Fixture(im)webView:decidePolicyForNavigationAction:decisionHandler:'
            ```
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let scheme = \"https\"",
        ]),
        triggeringExamples: #examples([
            """
            import WebKit
            @MainActor final class Fixture: NSObject, WKNavigationDelegate {
                func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                             decisionHandler answer: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                    answer(.↓allow)
                }
            }
            """.asExample(configuration: [
                "restricted_decider_usrs": [
                    "c:@M@main@objc(cs)Fixture(im)webView:decidePolicyForNavigationAction:decisionHandler:",
                ],
            ], testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let registered = configuration.restrictedDeciderUSRs
        guard !registered.isEmpty, let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Methods(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let symbols = WebNavigationSymbols(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.methods.compactMap { method in
            guard let body = method.body, let decision = symbols.decision(method, registered: registered),
                  let token = WebNavigationFlow(symbols: symbols, decision: decision).allowed(in: body.statements)
            else { return nil }
            let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Methods: SyntaxVisitor {
        var constants = FileLocalConstants()
        var methods = [FunctionDeclSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: OptionalBindingConditionSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionDeclSyntax) {
            if ["webView", "decidePolicy"].contains(node.name.text) {
                methods.append(node)
            }
        }
    }
}
