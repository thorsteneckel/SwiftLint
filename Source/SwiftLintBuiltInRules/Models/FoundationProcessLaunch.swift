import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A Foundation process launch with arguments supplied separately from its executable.
struct FoundationProcessLaunch {
    let run: FunctionCallExprSyntax
    let program: ExprSyntax
    let arguments: ExprSyntax?
    let environment: ExprSyntax?

    var inheritsEnvironment: Bool { environment == nil || environment?.is(NilLiteralExprSyntax.self) == true }

    var enclosingFunction: FunctionDeclSyntax? {
        var ancestor = Syntax(run).parent
        while let node = ancestor {
            if let function = node.as(FunctionDeclSyntax.self) {
                return function
            }
            ancestor = node.parent
        }
        return nil
    }
}

struct FoundationProcessCalls {
    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants
    private let calls: [FunctionCallExprSyntax]

    init?(file: SwiftLintFile, arguments: [String]) {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return nil }
        self.path = path
        self.arguments = arguments
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        constants = visitor.constants
        calls = visitor.runs
    }

    var launches: [FoundationProcessLaunch] { calls.compactMap(launch) }

    func symbol(_ token: TokenSyntax) -> ResolvedSymbolPath? {
        ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)
    }

    func value(_ expression: ExprSyntax?) -> ExprSyntax? {
        guard let expression else { return nil }
        var visited = Set<Int>()
        return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
    }

    func string(_ expression: ExprSyntax?) -> String? {
        value(expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
    }

    func argumentList(_ launch: FoundationProcessLaunch) -> [ExprSyntax]? {
        guard let arg = launch.arguments else { return [] }
        return value(arg)?.as(ArrayExprSyntax.self)?.elements.map(\.expression)
    }

    func usesInheritedEnvironment(_ launch: FoundationProcessLaunch) -> Bool {
        if launch.inheritsEnvironment {
            return true
        }
        guard let getter = value(launch.environment)?.as(MemberAccessExprSyntax.self) else { return false }
        return symbol(getter.declName.baseName)?.components == ["Foundation", "ProcessInfo", "environment"]
    }

    func executablePath(_ launch: FoundationProcessLaunch) -> String? {
        guard let call = value(launch.program)?.as(FunctionCallExprSyntax.self), let first = call.arguments.first,
              let label = first.label, ["filePath", "fileURLWithPath"].contains(label.text),
              let target = symbol(label)?.components, target.count == 3, target[1] == "URL",
              ["Foundation", "FoundationEssentials"].contains(target[0]),
              [
                  "init(fileURLWithPath:)",
                  "init(fileURLWithPath:isDirectory:)",
                  "init(filePath:directoryHint:relativeTo:)",
              ].contains(target[2]), let text = string(first.expression), text.hasPrefix("/") else { return nil }
        return text
    }

    private func launch(_ call: FunctionCallExprSyntax) -> FoundationProcessLaunch? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let target = symbol(member.declName.baseName)?.components else { return nil }
        if target == ["Foundation", "Process", "run(_:arguments:terminationHandler:)"],
           let url = call.arguments.first, url.label == nil,
           let argv = call.arguments.first(where: { $0.label?.text == "arguments" }) {
            return FoundationProcessLaunch(
                run: call, program: url.expression, arguments: argv.expression, environment: nil
            )
        }
        guard target == ["Foundation", "Process", "run()"], call.arguments.isEmpty,
              let name = member.base?.as(DeclReferenceExprSyntax.self)?.baseName,
              let binding = constants.initializer(for: name, in: path, arguments: arguments),
              let creation = binding.expression.as(FunctionCallExprSyntax.self), creation.arguments.isEmpty,
              let type = creation.calledExpression.lastToken(viewMode: .sourceAccurate),
              symbol(type)?.components == ["Foundation", "Process"],
              let item = call.parent?.as(TryExprSyntax.self)?.parent?.as(CodeBlockItemSyntax.self),
              let list = item.parent?.as(CodeBlockItemListSyntax.self), let index = list.index(of: item)
        else { return nil }
        return configured(call, binding: binding.offset, preceding: list[..<index].reversed())
    }

    private func configured(
        _ call: FunctionCallExprSyntax, binding: Int, preceding: some Sequence<CodeBlockItemSyntax>
    ) -> FoundationProcessLaunch? {
        var settings = [String: ExprSyntax]()
        let properties: Set<String> = [
            "arguments",
            "executableURL",
            "environment",
            "currentDirectoryURL",
            "standardInput",
            "standardOutput",
            "standardError",
            "qualityOfService",
        ]
        for item in preceding {
            if let variable = item.item.as(VariableDeclSyntax.self),
               let pattern = variable.bindings.onlyElement?.pattern.as(IdentifierPatternSyntax.self),
               pattern.identifier.positionAfterSkippingLeadingTrivia.utf8Offset == binding {
                guard let program = settings["executableURL"] else { return nil }
                return FoundationProcessLaunch(
                    run: call, program: program, arguments: settings["arguments"],
                    environment: settings["environment"]
                )
            }
            guard let assignment = item.item.as(InfixOperatorExprSyntax.self),
                  assignment.operator.is(AssignmentExprSyntax.self),
                  let member = assignment.leftOperand.as(MemberAccessExprSyntax.self),
                  let name = member.base?.as(DeclReferenceExprSyntax.self)?.baseName,
                  constants.initializer(for: name, in: path, arguments: arguments)?.offset == binding,
                  !assignment.rightOperand.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == name.text }),
                  properties.contains(member.declName.baseName.text),
                  symbol(member.declName.baseName)?.components ==
                    ["Foundation", "Process", member.declName.baseName.text]
            else { return nil }
            if settings[member.declName.baseName.text] == nil {
                settings[member.declName.baseName.text] = assignment.rightOperand
            }
        }
        return nil
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var runs = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "run" {
                runs.append(node)
            }
        }
    }
}
