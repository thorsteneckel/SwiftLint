import Foundation
import SwiftSyntax

/// Determines which execution context immediately owns an expression.
final class CooperativeExecutionContext {
    let path: URL
    let arguments: [String]
    let dedicatedExecutors: Set<String>
    private var isolation = [SyntaxIdentifier: Bool]()

    init(path: URL, arguments: [String], dedicatedExecutors: Set<String>) {
        self.path = path
        self.arguments = arguments
        self.dedicatedExecutors = dedicatedExecutors
    }

    func contains(_ expression: ExprSyntax) -> Bool {
        let position = expression.positionAfterSkippingLeadingTrivia
        var ancestor = expression.parent
        while let node = ancestor {
            if let closure = node.as(ClosureExprSyntax.self), closure.statements.position <= position {
                return closureRunsCooperatively(closure)
            }
            if let function = node.as(FunctionDeclSyntax.self) {
                guard let body = function.body, body.position <= position else { return false }
                return function.signature.effectSpecifiers?.asyncSpecifier != nil || isMainActor(function.name)
            }
            if let initializer = node.as(InitializerDeclSyntax.self) {
                guard let body = initializer.body, body.position <= position else { return false }
                return initializer.signature.effectSpecifiers?.asyncSpecifier != nil ||
                    isMainActor(initializer.initKeyword)
            }
            if let accessor = node.as(AccessorDeclSyntax.self), accessor.effectSpecifiers?.asyncSpecifier != nil {
                return true
            }
            if let binding = node.as(PatternBindingSyntax.self), let accessor = binding.accessorBlock,
               accessor.position <= position, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier {
                return isMainActor(name)
            }
            ancestor = node.parent
        }
        return false
    }

    private func isMainActor(_ name: TokenSyntax) -> Bool {
        if let result = isolation[name.id] {
            return result
        }
        let result = resolved(name)?.isMainActorIsolated == true
        isolation[name.id] = result
        return result
    }

    private func closureRunsCooperatively(_ closure: ClosureExprSyntax) -> Bool {
        let parent = enclosingCall(closure)
        let callee = parent?.calledExpression.lastToken(viewMode: .sourceAccurate)
        let function = callee.flatMap(resolved)?.components
        if let parent, parent.arguments.contains(where: { $0.label?.text == "executorPreference" }) {
            return false
        }
        if let function, dedicatedExecutors.contains(function.joined(separator: ".")) {
            return false
        }
        if closure.signature?.effectSpecifiers?.asyncSpecifier != nil {
            return true
        }
        for element in closure.signature?.attributes ?? [] {
            if let name = element.as(AttributeSyntax.self)?.attributeName.lastToken(viewMode: .sourceAccurate),
               resolved(name)?.preciseIdentifier == "s:ScM" {
                return true
            }
        }
        guard let function, let parent else { return false }
        if let item = closure.parent?.as(LabeledExprSyntax.self),
           !["operation", "execute"].contains(item.label?.text ?? "") {
            return false
        }
        if function == ["Swift", "Task"] || (function.count == 3 && function.first == "Swift" &&
            function[1] == "Task" && function[2].hasPrefix("detached(")) {
            return true
        }
        guard function.count == 3, function[0] == "Dispatch", function[1] == "DispatchQueue",
              function[2].hasPrefix("async("), let method = parent.calledExpression.as(MemberAccessExprSyntax.self),
              let name = method.base?.as(MemberAccessExprSyntax.self)?.declName.baseName else { return false }
        return resolved(name)?.components == ["Dispatch", "DispatchQueue", "main"]
    }

    private func enclosingCall(_ closure: ClosureExprSyntax) -> FunctionCallExprSyntax? {
        if let call = closure.parent?.as(FunctionCallExprSyntax.self), call.trailingClosure?.id == closure.id {
            return call
        }
        guard let item = closure.parent?.as(LabeledExprSyntax.self),
              item.expression.id == closure.id else { return nil }
        return item.parent?.parent?.as(FunctionCallExprSyntax.self)
    }

    private func resolved(_ token: TokenSyntax) -> ResolvedSymbolPath? {
        ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)
    }
}
