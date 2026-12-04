import Foundation
import SwiftLintCore
import SwiftSyntax

/// Civil-day operations on calendars that obtain their time zone from the user's environment.
struct UserCalendarDayCalls {
    enum Input {
        case today
        case instant(ExprSyntax)
    }

    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants

    static func positions(
        in file: SwiftLintFile,
        path: URL,
        arguments: [String],
        businessTypes: Set<String>,
        matching: (Input, Self) -> Bool
    ) -> [AbsolutePosition] {
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let resolver = Self(path: path, arguments: arguments, constants: visitor.constants)
        var owners = EnclosingTypeNames(path: path, arguments: arguments)
        return visitor.calls.compactMap { call, member in
            let name = member.declName.baseName
            guard let owner = owners.name(containing: name), businessTypes.contains(owner),
                  let base = member.base, resolver.usesUserZone(base),
                  let inputs = resolver.inputs(for: call, method: name),
                  inputs.contains(where: { matching($0, resolver) }) else { return nil }
            return name.positionAfterSkippingLeadingTrivia
        }
    }

    func immutableValue(_ expression: ExprSyntax) -> ExprSyntax? {
        var current = expression
        var visited = Set<Int>()
        while let value = constants.value(of: current, in: path, arguments: arguments, visited: &visited) {
            guard let item = value.as(TupleExprSyntax.self)?.elements.onlyElement,
                  item.label == nil, item.trailingComma == nil else { return value }
            current = item.expression
        }
        return nil
    }

    func foundation(_ token: TokenSyntax, path expected: [String]) -> Bool {
        guard let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true),
              let module = symbol.components.first, ["Foundation", "FoundationEssentials"].contains(module)
        else { return false }
        return symbol.components.dropFirst().elementsEqual(expected)
    }

    private func usesUserZone(_ expression: ExprSyntax) -> Bool {
        guard let value = immutableValue(expression) else { return false }
        if let name = value.as(MemberAccessExprSyntax.self)?.declName.baseName,
           ["current", "autoupdatingCurrent"].contains(name.text) {
            return foundation(name, path: ["Calendar", name.text]) || foundation(name, path: ["NSCalendar", name.text])
        }
        if let label = value.as(FunctionCallExprSyntax.self)?.arguments.onlyElement?.label, label.text == "identifier" {
            return foundation(label, path: ["Calendar", "init(identifier:)"])
        }
        return false
    }

    private func inputs(for call: FunctionCallExprSyntax, method: TokenSyntax) -> [Input]? {
        let args = Array(call.arguments.map(\.expression))
        let operation: String
        let inputs: [Input]
        switch (method.text, args.count) {
        case ("isDateInToday", 1):
            operation = "isDateInToday(_:)"
            inputs = [.today]
        case ("startOfDay", 1):
            operation = "startOfDay(for:)"
            inputs = [.instant(args[0])]
        case ("isDate", 2):
            operation = "isDate(_:inSameDayAs:)"
            inputs = args.map(Input.instant)
        case ("isDate", 3) where isDay(args[2]):
            operation = "isDate(_:equalTo:toGranularity:)"
            inputs = args.prefix(2).map(Input.instant)
        case ("dateInterval", 2) where isDay(args[0]):
            operation = "dateInterval(of:for:)"
            inputs = [.instant(args[1])]
        case ("component", 2) where isDay(args[0]):
            operation = "component(_:from:)"
            inputs = [.instant(args[1])]
        case ("dateComponents", 2):
            guard let components = immutableValue(args[0])?.as(ArrayExprSyntax.self),
                  components.elements.contains(where: { isDay($0.expression) }) else { return nil }
            operation = "dateComponents(_:from:)"
            inputs = [.instant(args[1])]
        default: return nil
        }
        return foundation(method, path: ["Calendar", operation]) ? inputs : nil
    }

    private func isDay(_ expression: ExprSyntax) -> Bool {
        guard let name = immutableValue(expression)?.as(MemberAccessExprSyntax.self)?.declName.baseName,
              name.text == "day" else { return false }
        return foundation(name, path: ["Calendar", "Component", "day"])
    }

    private final class Visitor: SyntaxVisitor {
        var calls = [(FunctionCallExprSyntax, MemberAccessExprSyntax)]()
        var constants = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  ["isDateInToday", "startOfDay", "isDate", "dateInterval", "component", "dateComponents"]
                    .contains(member.declName.baseName.text) else { return }
            calls.append((node, member))
        }
    }
}
