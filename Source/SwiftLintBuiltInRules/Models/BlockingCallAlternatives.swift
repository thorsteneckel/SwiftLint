import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Synchronous calls whose documented behavior may block the current execution thread.
struct BlockingCallAlternatives {
    let configured: [String: String]
    private let names: Set<String>

    init(configured: [String: String]) {
        self.configured = configured
        names = Set(configured.keys.compactMap { path in
            path.split(separator: ".").last?.split(separator: "(").first.map(String.init)
        })
    }

    func target(of call: FunctionCallExprSyntax) -> TokenSyntax? {
        guard let callee = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return nil }
        if let label = call.arguments.first?.label,
           ["contentsOf", "contentsOfFile"].contains(label.text) {
            return label
        }
        if names.contains(callee.text) || [
            "sleep",
            "usleep",
            "waitUntilExit",
            "readToEnd",
            "read",
            "write",
            "readDataToEndOfFile",
        ].contains(callee.text) {
            return callee
        }
        return nil
    }

    func suggestion(for call: FunctionCallExprSyntax, symbol: ResolvedSymbolPath) -> String? {
        let components = symbol.components
        if let alternative = configured[components.joined(separator: ".")] {
            return isSynchronous(symbol) ? alternative : nil
        }
        if ["c:@F@sleep", "c:@F@usleep"].contains(symbol.preciseIdentifier) {
            guard !isZero(call.arguments.first?.expression) else { return nil }
            return "Suspend with Task.sleep and handle cancellation"
        }
        guard let module = components.first, ["Foundation", "FoundationEssentials"].contains(module) else { return nil }
        return foundationSuggestion(components.dropFirst().joined(separator: "."), call: call)
    }

    private func foundationSuggestion(_ name: String, call: FunctionCallExprSyntax) -> String? {
        switch name {
        case "Thread.sleep(forTimeInterval:)", "Thread.sleep(until:)":
            guard !isZero(call.arguments.first?.expression) else { return nil }
            return "Suspend with Task.sleep and handle cancellation"
        case "Process.waitUntilExit()":
            return "Observe process completion with a termination handler"
        case "FileHandle.readToEnd()", "FileHandle.readDataToEndOfFile()", "FileHandle.read(upToCount:)":
            guard !isZero(call.arguments.first?.expression) else { return nil }
            return "Read asynchronously or use a dedicated blocking I/O executor"
        case "FileHandle.write(contentsOf:)", "Data.write(to:options:)":
            return "Write asynchronously or use a dedicated blocking I/O executor"
        case "Data.init(contentsOf:options:)", "String.init(contentsOf:encoding:)",
             "String.init(contentsOfFile:encoding:)":
            return "Use URLSession for a network resource or a dedicated blocking I/O executor for file reads"
        default:
            return nil
        }
    }

    private func isSynchronous(_ symbol: ResolvedSymbolPath) -> Bool {
        guard let text = symbol.declarationText else { return false }
        let tree = Parser.parse(source: "struct Container {\n" + text + "\n}")
        guard let item = tree.statements.first?.item.as(StructDeclSyntax.self)?.memberBlock.members.onlyElement
        else { return false }
        if let function = item.decl.as(FunctionDeclSyntax.self) {
            return function.signature.effectSpecifiers?.asyncSpecifier == nil
        }
        if let initializer = item.decl.as(InitializerDeclSyntax.self) {
            return initializer.signature.effectSpecifiers?.asyncSpecifier == nil
        }
        return false
    }

    private func isZero(_ expression: ExprSyntax?) -> Bool {
        let operand: ExprSyntax?
        if let prefix = expression?.as(PrefixOperatorExprSyntax.self), ["+", "-"].contains(prefix.operator.text) {
            operand = prefix.expression
        } else {
            operand = expression
        }
        return operand?.as(IntegerLiteralExprSyntax.self)?.isZero == true ||
            operand?.as(FloatLiteralExprSyntax.self)?.isZero == true
    }
}
