import Foundation
import SwiftLexicalLookup
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FileExistencePreconditionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_existence_precondition",
        name: "File Existence Precondition",
        description: "Handle the file operation’s result directly when it immediately follows a path existence check",
        rationale: """
            Another process can change the file system between a fileExists query and the operation it guards.
            Preserve the intended handling of a missing source or an existing destination using the operation's
            result. When a new file must never overwrite an existing one, use an exclusive creation API,
            such as Data.write(to:options:) with .withoutOverwriting. The analyzer checks the Foundation FileManager
            singleton, the operation's argument labels and an identical literal path or immutable local binding.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func show(_ path: String) { print(FileManager.default.fileExists(atPath: path)) }
            """,
            """
            import Foundation
            func clean(_ path: String, _ other: String) throws {
                let fm = FileManager.default
                if fm.fileExists(atPath: path) { try fm.removeItem(atPath: other) }
            }
            """,
            """
            import Foundation
            func clean(_ path: String) throws { try FileManager.default.removeItem(atPath: path) }
            """,
            """
            import Foundation
            func report(_ path: String, manager: FileManager) throws {
                if manager.fileExists(atPath: path) { try manager.removeItem(atPath: path) }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func clean(_ path: String) throws {
                let fm = FileManager.default
                if fm.↓fileExists(atPath: path) { try fm.removeItem(atPath: path) }
            }
            """,
            """
            import Foundation
            func copy(_ source: String, _ destination: String) throws {
                let manager = FileManager.default
                if !manager.↓fileExists(atPath: destination) {
                    try manager.copyItem(atPath: source, toPath: destination)
                }
            }
            """,
            """
            import Foundation
            func create(_ path: String) {
                guard !FileManager.default.↓fileExists(atPath: path) else { return }
                FileManager.default.createFile(atPath: path, contents: nil)
            }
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
        guard let tree = file.foldedSyntaxTree else { return [] }
        let checks = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.checks)
        return checks.compactMap { check in
            guard check.condition.call.resolves(to: "fileExists(atPath:)", in: path, arguments: compilerArguments),
                  check.condition.hasStandardNegation(in: path, arguments: compilerArguments),
                  let action = check.actions.first(where: { $0.call.resolves(to: $0.name, in: path,
                                                                             arguments: compilerArguments)
                  })
            else { return nil }
            let reason = action.requiresNewFile
                ? "Use exclusive creation when an existing file must be preserved"
                : "Perform '\(action.call.member.text)' directly and handle its outcome for this path"
            let position = check.condition.call.member.positionAfterSkippingLeadingTrivia
            let location = Location(file: file, position: position)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private struct Check {
        let condition: Condition
        let actions: [Action]
    }

    private struct Condition {
        let call: ManagerCall
        let path: StablePath
        let negation: TokenSyntax?

        init?(_ conditions: ConditionElementListSyntax) {
            guard let expression = conditions.onlyElement?.condition.as(ExprSyntax.self), !expression.hasError
            else { return nil }
            let prefix = expression.as(PrefixOperatorExprSyntax.self)
            guard prefix == nil || prefix?.operator.text == "!",
                  let query = ManagerCall(prefix?.expression ?? expression),
                  query.member.text == "fileExists", let argument = query.arguments.onlyElement,
                  argument.label?.text == "atPath", let path = StablePath(argument.expression) else { return nil }
            call = query
            self.path = path
            negation = prefix?.operator
        }

        func hasStandardNegation(in file: URL, arguments: [String]) -> Bool {
            guard let negation else { return true }
            return ResolvedSymbolPath(at: negation, in: file, compilerArguments: arguments, requiringSystem: true)?
                .components == ["Swift", "Bool", "!(_:)"]
        }
    }

    private struct Action {
        let call: ManagerCall
        let name: String
        let requiresNewFile: Bool

        init?(_ item: CodeBlockItemSyntax?, path: StablePath, exists: Bool) {
            guard let expression = item?.firstOperation, let call = ManagerCall(expression) else { return nil }
            let label: String
            requiresNewFile = call.member.text == "createFile"
            switch (call.member.text, exists) {
            case ("removeItem", true):
                (name, label) = ("removeItem(atPath:)", "atPath")
            case ("copyItem", _), ("moveItem", _), ("linkItem", _):
                (name, label) = (call.member.text + "(atPath:toPath:)", exists ? "atPath" : "toPath")
            case ("createFile", false):
                (name, label) = ("createFile(atPath:contents:attributes:)", "atPath")
            case ("createDirectory", false):
                (name, label) = ("createDirectory(atPath:withIntermediateDirectories:attributes:)", "atPath")
            default: return nil
            }
            guard let argument = call.arguments.first(where: { $0.label?.text == label }),
                  StablePath(argument.expression) == path else { return nil }
            self.call = call
        }
    }

    private final class Visitor: SyntaxVisitor {
        var checks = [Check]()

        override func visitPost(_ node: IfExprSyntax) {
            guard let condition = Condition(node.conditions) else { return }
            append(condition, then: node.body.statements.first,
                   otherwise: node.elseBody?.as(CodeBlockSyntax.self)?.statements.first)
        }

        override func visitPost(_ node: GuardStmtSyntax) {
            guard let condition = Condition(node.conditions), let item = node.parent?.as(CodeBlockItemSyntax.self),
                  let list = item.parent?.as(CodeBlockItemListSyntax.self), let index = list.index(of: item)
            else { return }
            append(condition, then: list[list.index(after: index)...].first, otherwise: node.body.statements.first)
        }

        private func append(
            _ condition: Condition, then first: CodeBlockItemSyntax?, otherwise second: CodeBlockItemSyntax?
        ) {
            let exists = condition.negation == nil
            let actions = [
                Action(first, path: condition.path, exists: exists),
                Action(second, path: condition.path, exists: !exists),
            ].compactMap(\.self)
            if actions.isNotEmpty {
                checks.append(Check(condition: condition, actions: actions))
            }
        }
    }
}

private struct ManagerCall {
    let member: TokenSyntax
    let typeName: TokenSyntax
    let singleton: TokenSyntax
    let arguments: LabeledExprListSyntax

    init?(_ expression: ExprSyntax) {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let method = call.calledExpression.as(MemberAccessExprSyntax.self), let base = method.base
        else { return nil }
        let receiver: ExprSyntax?
        if base.is(DeclReferenceExprSyntax.self) {
            receiver = base.immutableLocal?.as(PatternBindingSyntax.self)?.initializer?.value
        } else {
            receiver = base
        }
        guard let shared = receiver?.as(MemberAccessExprSyntax.self), shared.declName.baseName.text == "default",
              let type = shared.base, let token = type.as(DeclReferenceExprSyntax.self)?.baseName ??
                  type.as(MemberAccessExprSyntax.self)?.declName.baseName, token.text == "FileManager"
        else { return nil }
        typeName = token
        singleton = shared.declName.baseName
        member = method.declName.baseName
        arguments = call.arguments
    }

    func resolves(to name: String, in file: URL, arguments: [String]) -> Bool {
        let references = [
            (typeName, ["FileManager"]),
            (singleton, ["FileManager", "default"]),
            (member, ["FileManager", name]),
        ]
        return references.allSatisfy { token, path in
            guard let symbol = ResolvedSymbolPath(at: token, in: file, compilerArguments: arguments,
                                                  requiringSystem: true) else { return false }
            return ["Foundation", "FoundationEssentials"].contains(symbol.components.first ?? "") &&
                symbol.components.dropFirst().elementsEqual(path)
        }
    }
}

private enum StablePath: Equatable {
    case binding(SyntaxIdentifier)
    case bytes([UInt8])

    init?(_ expression: ExprSyntax) {
        if let binding = expression.immutableLocal {
            self = .binding(binding.id)
        } else if let value = expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            self = .bytes(Array(value.utf8))
        } else {
            return nil
        }
    }
}

private extension ExprSyntax {
    var immutableLocal: Syntax? {
        guard let reference = `as`(DeclReferenceExprSyntax.self), let identifier = Identifier(reference.baseName)
        else { return nil }
        for result in reference.lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                guard let name = names.first?.syntax else { return nil }
                if let parameter = name.as(FunctionParameterSyntax.self),
                   parameter.attributes.isEmpty, !parameter.type.is(AttributedTypeSyntax.self) {
                    return Syntax(parameter)
                }
                guard let binding = name.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                      binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
                      variable.bindingSpecifier.tokenKind == .keyword(.let), variable.modifiers.isEmpty,
                      variable.attributes.isEmpty, variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent?
                          .is(CodeBlockSyntax.self) == true else { return nil }
                return Syntax(binding)
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }

    var unwrappedOperation: ExprSyntax {
        if let attempt = `as`(TryExprSyntax.self) {
            return attempt.expression.unwrappedOperation
        }
        if let assignment = `as`(InfixOperatorExprSyntax.self), assignment.operator.is(AssignmentExprSyntax.self),
           assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) {
            return assignment.rightOperand.unwrappedOperation
        }
        return self
    }
}

private extension CodeBlockItemSyntax {
    var firstOperation: ExprSyntax? {
        if let expression = item.as(ExprSyntax.self) {
            return expression.unwrappedOperation
        }
        if let returned = item.as(ReturnStmtSyntax.self) {
            return returned.expression?.unwrappedOperation
        }
        if let block = item.as(DoStmtSyntax.self) {
            return block.body.statements.first?.firstOperation
        }
        return item.as(VariableDeclSyntax.self)?.bindings.onlyElement?.initializer?.value.unwrappedOperation
    }
}
