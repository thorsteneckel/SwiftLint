import SwiftLintCore
import SwiftSyntax

struct DelegateCompletionCountRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "delegate_completion_count",
        name: "Delegate Completion Count",
        description: "Call a single-response delegate completion handler exactly once on each normal exit",
        rationale: """
            A WebKit navigation decision or URLSession response disposition supplies one answer.
            Dropping the completion can stall the operation. Delivering twice violates the callback contract.
            This check follows direct calls, returns, if/guard branches, boolean or navigation-type switches,
            and straight-line defers. It leaves transferred or asynchronously captured handlers to their owner.
            Ordinary cleanup may follow the callback.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import WebKit
            final class Delegate: NSObject, WKNavigationDelegate {
                func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                             decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                    reply(.allow)
                    print("Navigation decision sent")
                }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import WebKit
            final class Delegate: NSObject, WKNavigationDelegate {
                func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                             decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                    if action.shouldPerformDownload { reply(.download) }
                    ↓reply(.allow)
                }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard AppleCompilerTarget.matches(compilerArguments), let tree = file.foldedSyntaxTree else { return [] }
        let finder = DelegateCompletionVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.methods.isEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = DelegateCompletionSymbols(path: path, arguments: compilerArguments,
                                                types: types, constants: finder.constants)
        return finder.methods.flatMap { method -> [StyleViolation] in
            guard let body = method.body, let handler = symbols.handler(of: method) else { return [] }
            return DelegateCompletionFlow(handler: handler, symbols: symbols).findings(in: body).map { finding in
                let reason = finding.missing ? "This path exits without calling the delegate completion handler"
                    : "This path calls the delegate completion handler more than once"
                let location = Location(file: file, position: finding.token.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location, reason: reason)
            }
        }
    }
}

private final class DelegateCompletionVisitor: SyntaxVisitor {
    var methods = [FunctionDeclSyntax]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionDeclSyntax) {
        let last = node.signature.parameterClause.parameters.last?.firstName.text
        if ["webView", "urlSession"].contains(node.name.text), ["completionHandler", "decisionHandler"].contains(last) {
            methods.append(node)
        }
    }
}
