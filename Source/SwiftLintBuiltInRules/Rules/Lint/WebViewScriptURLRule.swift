import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct WebViewScriptURLRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "web_view_script_url",
        name: "Web View Script URL",
        description: "Avoid navigating a web view to a literal javascript: URL",
        rationale: """
            A javascript: URL requests script execution in a navigation context. Keep deliberate script evaluation
            separate from loading a document. This rule resolves WebKit navigation calls, Foundation URL and
            URLRequest initializers, and immutable aliases. It checks the scheme of a known URL.

            Use the navigation delegate or WebPage navigation policy to decide which external requests the app
            accepts at runtime. A dynamic URL can also arrive from links and redirects.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.loads.compactMap { load in
            guard resolver.hasScriptURL(at: load.name, argument: load.argument) else { return nil }
            let location = Location(file: file, position: load.argument.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }
}

private extension WebViewScriptURLRule {
    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var loads = [(name: TokenSyntax, argument: ExprSyntax)]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: OptionalBindingConditionSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  name.text == "load", let argument = node.arguments.onlyElement, argument.label == nil else { return }
            loads.append((name, argument.expression))
        }
    }

    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func hasScriptURL(at name: TokenSyntax, argument: ExprSyntax) -> Bool {
            guard let load = symbol(name), load == ["WebKit", "WKWebView", "load(_:)"] ||
                load == ["WebKit", "WebPage", "load(_:)"],
                let value = immutable(argument) else { return false }

            let url: ExprSyntax
            if let request = value.as(FunctionCallExprSyntax.self), let first = request.arguments.first,
               let label = first.label, label.text == "url",
               symbol(label) == ["Foundation", "URLRequest", "init(url:cachePolicy:timeoutInterval:)"] {
                url = first.expression
            } else {
                guard load[1] == "WebPage" else { return false }
                url = value
            }

            var visited = Set<Int>()
            var current = url
            while let value = constants.value(of: current, in: path, arguments: arguments, visited: &visited) {
                if let unwrap = value.as(ForceUnwrapExprSyntax.self) {
                    current = unwrap.expression
                    continue
                }
                guard let makeURL = value.as(FunctionCallExprSyntax.self), let first = makeURL.arguments.onlyElement,
                      let label = first.label, label.text == "string", let initializer = symbol(label),
                      ["Foundation", "FoundationEssentials"].contains(initializer.first),
                      Array(initializer.dropFirst()) == ["URL", "init(string:)"],
                      let text = immutable(first.expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
                else { return false }
                return URL(string: text)?.scheme?.lowercased() == "javascript"
            }
            return false
        }

        private func immutable(_ expression: ExprSyntax) -> ExprSyntax? {
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }

        private func symbol(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)?.components
        }
    }
}
