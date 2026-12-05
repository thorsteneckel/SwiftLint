import Foundation
import SwiftParser
import SwiftSyntax

/// Resolves the Apple home lookup and each literal component of a hand-built app directory.
struct AppStoragePath {
    let symbols: FoundationFileSymbols
    let constants: FileLocalConstants

    func components(of expression: ExprSyntax) -> [String]? {
        var current = expression
        var visited = Set<Int>()
        var components = [String]()
        while let value = constants.value(of: current, in: symbols.path, arguments: symbols.arguments,
                                          visited: &visited) {
            if let home = value.as(MemberAccessExprSyntax.self), let base = home.base,
               symbols.isKnownManager(base, constants: constants),
               symbols.isFoundation(home.declName.baseName, owner: .manager, matching: {
                   $0 == "homeDirectoryForCurrentUser"
               }) {
                return components
            }
            guard let call = value.as(FunctionCallExprSyntax.self), let first = call.arguments.first,
                  let name = call.calledExpression.lastToken(viewMode: .sourceAccurate), call.trailingClosure == nil
            else { return nil }
            if ["fileURLWithPath", "filePath"].contains(first.label?.text) {
                guard call.arguments.dropFirst().allSatisfy({ isDirectoryHint($0) }),
                      symbols.isFoundation(name, owner: .url, matching: {
                          $0.hasPrefix("init(\(first.label?.text ?? ""):")
                      }), let prefix = homePath(first.expression) else { return nil }
                return prefix + components
            }
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                  call.arguments.dropFirst().allSatisfy({ isDirectoryHint($0) }),
                  symbols.isFoundation(name, owner: .url, matching: {
                      $0.hasPrefix("appendingPathComponent(") || $0 == "appending(path:directoryHint:)"
                  }), let part = literal(first.expression) else { return nil }
            components.insert(contentsOf: part.components(separatedBy: "/"), at: 0)
            current = base
        }
        return nil
    }

    private func isDirectoryHint(_ arg: LabeledExprSyntax) -> Bool {
        switch arg.label?.text {
        case "isDirectory":
            return arg.expression.as(BooleanLiteralExprSyntax.self)?.literal.text == "true"
        case "directoryHint":
            guard let name = arg.expression.as(MemberAccessExprSyntax.self)?.declName.baseName else { return false }
            return symbols.isFoundation(name, owner: .url) { $0 == "isDirectory" }
        default:
            return false
        }
    }

    private func homePath(_ input: ExprSyntax) -> [String]? {
        guard let value = resolved(input) else { return nil }
        if isHome(value) {
            return []
        }
        guard let binary = value.as(InfixOperatorExprSyntax.self),
              let plus = binary.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              plus.text == "+", standard(plus, "+(_:_:)"), let lhs = resolved(binary.leftOperand), isHome(lhs),
              let suffix = literal(binary.rightOperand), suffix.hasPrefix("/") else { return nil }
        return String(suffix.dropFirst()).components(separatedBy: "/")
    }

    private func isHome(_ value: ExprSyntax) -> Bool {
        if homeFunction(value) || processHome(value) {
            return true
        }
        if let unwrap = value.as(ForceUnwrapExprSyntax.self), let inner = resolved(unwrap.expression) {
            return processHome(inner)
        }
        guard let binary = value.as(InfixOperatorExprSyntax.self),
              let coalesce = binary.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              coalesce.text == "??", standard(coalesce, "??(_:_:)"),
              let lhs = resolved(binary.leftOperand), let rhs = resolved(binary.rightOperand) else { return false }
        return processHome(lhs) && homeFunction(rhs)
    }

    private func processHome(_ expression: ExprSyntax) -> Bool {
        guard let lookup = expression.as(SubscriptCallExprSyntax.self), let key = lookup.arguments.onlyElement,
              key.label == nil, literal(key.expression) == "HOME", standard(lookup.leftSquare, "subscript(_:)"),
              let env = lookup.calledExpression.as(MemberAccessExprSyntax.self),
              let process = env.base?.as(MemberAccessExprSyntax.self),
              let owner = process.base?.lastToken(viewMode: .sourceAccurate),
              foundation(owner, "ProcessInfo", ["Foundation.NSProcessInfo"]),
              foundation(process.declName.baseName, "processInfo", ["Foundation.NSProcessInfo"]),
              foundation(env.declName.baseName, "environment", ["Foundation.NSProcessInfo"]) else { return false }
        return true
    }

    private func homeFunction(_ expr: ExprSyntax) -> Bool {
        guard let call = expr.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              let name = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return false }
        return foundation(name, "NSHomeDirectory()", ["Foundation.NSPathUtilities"])
    }

    private func literal(_ expr: ExprSyntax) -> String? {
        resolved(expr)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
    }

    private func resolved(_ expr: ExprSyntax) -> ExprSyntax? {
        var visited = Set<Int>()
        return constants.value(of: expr, in: symbols.path, arguments: symbols.arguments, visited: &visited)
    }

    private func standard(_ token: TokenSyntax, _ name: String) -> Bool {
        token.refersToStandardLibrarySymbol(named: name, in: symbols.path, compilerArguments: symbols.arguments)
    }

    private func foundation(_ token: TokenSyntax, _ name: String, _ modules: Set<String>) -> Bool {
        token.refersToSystemSymbol(
            named: name, inModules: modules, in: symbols.path, compilerArguments: symbols.arguments
        )
    }
}
