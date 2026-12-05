import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Compiler contracts for single-response delegate APIs and the callback parameter on each implementation.
struct DelegateCompletionSymbols {
    let path: URL
    let arguments: [String]
    let types: SourceKitExpressionTypes
    let constants: FileLocalConstants

    private static let requirements: Set<String> = [
        "c:objc(pl)WKNavigationDelegate(im)webView:decidePolicyForNavigationAction:decisionHandler:",
        "c:objc(pl)WKNavigationDelegate(im)webView:decidePolicyForNavigationResponse:decisionHandler:",
        "c:objc(pl)WKNavigationDelegate(im)webView:decidePolicyForNavigationAction:preferences:decisionHandler:",
        "c:objc(pl)NSURLSessionDataDelegate(im)URLSession:dataTask:didReceiveResponse:completionHandler:",
        "c:objc(pl)NSURLSessionTaskDelegate(im)URLSession:task:willBeginDelayedRequest:completionHandler:",
    ]

    func handler(of method: FunctionDeclSyntax) -> TokenSyntax? {
        guard let last = method.signature.parameterClause.parameters.last,
              ["completionHandler", "decisionHandler"].contains(last.firstName.text),
              let entries = cursor(method.name)?["key.overrides"] as? [[String: any SourceKitRepresentable]],
              entries.contains(where: { entry in
                  guard let usr = entry["key.usr"] as? String else { return false }
                  return Self.requirements.contains(usr)
              }) else { return nil }
        return last.secondName ?? last.firstName
    }

    func references(_ node: some SyntaxProtocol, handler: TokenSyntax) -> Bool {
        node.tokens(viewMode: .sourceAccurate).contains { token in
            guard token.text == handler.text else { return false }
            guard let info = cursor(token), info["key.kind"] is String else { return true }
            return matchesParameter(info, handler: handler)
        }
    }

    func selectsHandler(_ reference: TokenSyntax, handler: TokenSyntax) -> Bool {
        guard reference.text == handler.text, let info = cursor(reference) else { return false }
        return matchesParameter(info, handler: handler)
    }

    private func matchesParameter(_ info: [String: any SourceKitRepresentable], handler: TokenSyntax) -> Bool {
        guard path.matchesSourceKitFilePath(info["key.filepath"] as? String), let offset = info["key.offset"] as? Int64
        else { return false }
        return offset == handler.positionAfterSkippingLeadingTrivia.utf8Offset
    }

    func predicate(_ list: ConditionElementListSyntax, handler: TokenSyntax) -> DelegateCompletionPredicate? {
        guard !references(list, handler: handler), !containsNever(list),
              let element = list.onlyElement?.condition else { return nil }
        if let optional = element.as(OptionalBindingConditionSyntax.self) {
            guard let value = optional.initializer?.value, types[value]?.hasPrefix("Swift.Optional<") == true,
                  value.is(DeclReferenceExprSyntax.self) || value.is(MemberAccessExprSyntax.self),
                  hasRuntimeInput(value) else { return nil }
            return .unknown
        }
        guard let expression = element.as(ExprSyntax.self) else { return nil }
        return predicate(expression)
    }

    func predicate(_ expression: ExprSyntax) -> DelegateCompletionPredicate? {
        var base = expression
        var negated = false
        if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "!",
           prefix.operator.refersToStandardLibrarySymbol(named: "!(_:)", in: path, compilerArguments: arguments) {
            base = prefix.expression
            negated = true
        }
        if let literal = base.as(BooleanLiteralExprSyntax.self) {
            return .constant((literal.literal.text == "true") != negated)
        }
        if let ref = base.as(DeclReferenceExprSyntax.self), types[base] == "Swift.Bool",
           let binding = constants.initializer(for: ref.baseName, in: path, arguments: arguments) {
            var visited = Set<Int>()
            guard let initializer = constants.value(of: binding.expression, in: path, arguments: arguments,
                                                    visited: &visited) else { return nil }
            if let literal = initializer.as(BooleanLiteralExprSyntax.self) {
                return .constant((literal.literal.text == "true") != negated)
            }
            guard mayVary(initializer) else { return nil }
            return .immutable(binding.offset, negated: negated)
        }
        return mayVary(base) ? .unknown : nil
    }

    private func mayVary(_ base: ExprSyntax) -> Bool {
        if let operation = base.as(InfixOperatorExprSyntax.self) {
            guard let token = operation.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["==", "!=", "<", ">", "<=", ">="].contains(token.text),
                  token.refersToStandardLibrarySymbol(named: token.text + "(_:_:)", in: path,
                                                      compilerArguments: arguments),
                  operation.leftOperand.trimmedDescription != operation.rightOperand.trimmedDescription
            else { return false }
            guard mayCompare(operation.leftOperand, to: operation.rightOperand) ||
                mayCompare(operation.rightOperand, to: operation.leftOperand) else { return false }
        } else if !base.is(DeclReferenceExprSyntax.self), !base.is(MemberAccessExprSyntax.self) {
            return false
        }
        return hasRuntimeInput(base)
    }

    private func mayCompare(_ value: ExprSyntax, to literal: ExprSyntax) -> Bool {
        guard value.is(DeclReferenceExprSyntax.self) || value.is(MemberAccessExprSyntax.self) else { return false }
        if literal.is(NilLiteralExprSyntax.self) {
            return types[value]?.hasPrefix("Swift.Optional<") == true
        }
        guard let token = literal.as(IntegerLiteralExprSyntax.self)?.literal.text, let number = Int64(token),
              let name = value.as(MemberAccessExprSyntax.self)?.declName.baseName, name.text == "expectedContentLength",
              name.refersToSystemSymbol(named: "expectedContentLength", inModules: ["Foundation.NSURLResponse"],
                                        in: path, compilerArguments: arguments) else { return false }
        // URLResponse uses -1 for an unknown length. These Int64 thresholds admit values on either side.
        return (0..<Int64.max).contains(number)
    }

    func isNavigationTypeInput(_ expression: ExprSyntax) -> Bool {
        var visited = Set<Int>()
        guard let value = constants.value(of: expression, in: path, arguments: arguments, visited: &visited),
              let name = value.as(MemberAccessExprSyntax.self)?.declName.baseName, name.text == "navigationType"
        else { return false }
        return name.refersToSystemSymbol(named: "navigationType", inModules: ["WebKit.WKNavigationAction"],
                                         in: path, compilerArguments: arguments)
    }

    func containsNever(_ node: some SyntaxProtocol) -> Bool {
        let visitor = NeverCallVisitor(types: types)
        visitor.walk(node)
        return visitor.found
    }

    func hasRuntimeInput(_ node: some SyntaxProtocol) -> Bool {
        node.tokens(viewMode: .sourceAccurate).contains { token in
            guard case .identifier = token.tokenKind, let kind = cursor(token)?["key.kind"] as? String
            else { return false }
            return ["parameter", "instance", "local", "global"].contains { kind == "source.lang.swift.ref.var." + $0 }
        }
    }

    func navigationCase(_ name: TokenSyntax) -> String? {
        guard let info = cursor(name), info["key.kind"] as? String == "source.lang.swift.ref.enumelement",
              info["key.modulename"] as? String == "WebKit.WKNavigationAction",
              info["key.is_system"]?.isEqualTo(true) == true else { return nil }
        return info["key.usr"] as? String
    }

    private func cursor(_ name: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        ).sendIfNotDisabled()
    }
}

private final class NeverCallVisitor: SyntaxVisitor {
    let types: SourceKitExpressionTypes
    var found = false

    init(types: SourceKitExpressionTypes) {
        self.types = types
        super.init(viewMode: .sourceAccurate)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if types[node] == "Swift.Never" {
            found = true
        }
    }
}

enum DelegateCompletionPredicate {
    case constant(Bool)
    case immutable(Int, negated: Bool)
    case unknown
}
