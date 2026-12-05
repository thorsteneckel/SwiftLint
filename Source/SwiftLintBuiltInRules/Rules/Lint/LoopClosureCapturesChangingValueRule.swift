import Foundation
import SwiftLexicalLookup
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct LoopClosureCapturesChangingValueRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "loop_closure_captures_changing_value",
        name: "Loop Closure Captures Changing Value",
        description: "This stored closure reads an outer variable that changes after the closure is created",
        rationale: """
            A closure can read the final value of an outer variable instead of its value on the iteration
            that created it. If each closure needs a snapshot, copy the scalar to a local let in the loop
            and capture that constant. The analyzer checks closures appended to a standard array that is
            returned after the loop. Each closure must read the same local scalar that the loop then updates.
            A for-in element already has its own binding on each iteration.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            func readers(_ values: [Int]) -> [() -> Int] {
                var out = [() -> Int]()
                for value in values { out.append { value } }
                return out
            }
            """,
            """
            func readers(_ values: [Int]) -> [() -> Int] {
                var out = [() -> Int](), counter = 0
                for _ in values {
                    let snapshot = counter
                    out.append { [snapshot] in snapshot }
                    counter += 1
                }
                return out
            }
            """,
            """
            func readers() -> [() -> Int] {
                var out = [() -> Int](), counter = 0
                while counter < 3 { out.append { [saved = counter] in saved }; counter += 1 }
                return out
            }
            """,
            """
            func log(_ values: [Int]) {
                var counter = 0
                for _ in values { { print(counter) }(); counter += 1 }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func readers(_ values: [Int]) -> [() -> Int] {
                var out = [() -> Int](), counter = 0
                for _ in values { out.append { ↓counter }; counter += 1 }
                return out
            }
            """,
            """
            func actions(_ values: [String]) -> [() -> Void] {
                var out = [() -> Void](), current = ""
                for value in values { out.append { print(↓current) }; current = value }
                return out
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
        let captures = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.captures)
        guard captures.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return captures.compactMap { capture in
            guard capture.isStandard(types: types, path: path, arguments: compilerArguments) else { return nil }
            let position = capture.read.positionAfterSkippingLeadingTrivia
            let reason = "The loop writes '\(capture.read.trimmedDescription)' after storing this closure. " +
                "Capture an iteration-local constant if each closure needs its own value"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position), reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var captures = [Capture]()

        override func visitPost(_ node: ForStmtSyntax) { collect(node.body) }

        override func visitPost(_ node: WhileStmtSyntax) { collect(node.body) }

        override func visitPost(_ node: RepeatStmtSyntax) { collect(node.body) }

        private func collect(_ body: CodeBlockSyntax) {
            if let capture = Capture(body) {
                captures.append(capture)
            }
        }
    }
}

private struct Capture {
    let array: ExprSyntax
    let read: ExprSyntax
    let symbols: [(TokenSyntax, String)]

    init?(_ body: CodeBlockSyntax) {
        guard !body.hasError, let loopItem = body.parent?.parent?.as(CodeBlockItemSyntax.self),
              let siblings = loopItem.parent?.as(CodeBlockItemListSyntax.self),
              let loopIndex = siblings.index(of: loopItem)
        else { return nil }
        let after = siblings.index(after: loopIndex)
        guard after != siblings.endIndex, let returned = siblings[after].item.as(ReturnStmtSyntax.self)?.expression,
              let stored = returned.mutableLocal, stored.position < body.position, body.statements.count >= 2,
              let update = body.statements.last?.item.as(InfixOperatorExprSyntax.self),
              let changed = update.leftOperand.mutableLocal, changed.position < body.position,
              let write = update.writeSymbols,
              let append = body.statements.dropLast().last?.item.as(FunctionCallExprSyntax.self),
              let member = append.calledExpression.as(MemberAccessExprSyntax.self), let array = member.base,
              member.declName.baseName.text == "append", array.mutableLocal?.id == stored.id,
              let closure = append.singleClosure, closure.signature?.capture == nil,
              let statement = closure.statements.onlyElement?.item,
              let expression = statement.as(ReturnStmtSyntax.self)?.expression ?? statement.as(ExprSyntax.self),
              let use = expression.read(of: changed) else { return nil }
        self.array = array
        read = use.value
        symbols = [(member.declName.baseName, "append(_:)")] + write + use.symbols
    }

    func isStandard(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard types[array]?.hasPrefix("Swift.Array<") == true, let value = types[read],
              ["Swift.Bool", "Swift.Int", "Swift.UInt", "Swift.Float", "Swift.Double", "Swift.String"].contains(value)
        else { return false }
        return symbols.allSatisfy { token, symbol in
            token.refersToStandardLibrarySymbol(named: symbol, in: path, compilerArguments: arguments)
        }
    }
}

private extension FunctionCallExprSyntax {
    var singleClosure: ClosureExprSyntax? {
        guard additionalTrailingClosures.isEmpty else { return nil }
        if let trailingClosure {
            return arguments.isEmpty ? trailingClosure : nil
        }
        guard let argument = arguments.onlyElement, argument.label == nil else { return nil }
        return argument.expression.as(ClosureExprSyntax.self)
    }
}

private extension InfixOperatorExprSyntax {
    var writeSymbols: [(TokenSyntax, String)]? {
        if `operator`.is(AssignmentExprSyntax.self) {
            guard let next = rightOperand.declaration, next.id != leftOperand.declaration?.id else { return nil }
            return []
        }
        guard let token = `operator`.as(BinaryOperatorExprSyntax.self)?.operator,
              ["+=", "-="].contains(token.text) else { return nil }
        if let number = rightOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue, number != 0 {
            return [(token, token.text + "(_:_:)")]
        }
        if token.text == "+=", let string = rightOperand.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
           !string.isEmpty {
            return [(token, "+=(_:_:)")]
        }
        return nil
    }
}

private extension ExprSyntax {
    typealias Read = (value: ExprSyntax, symbols: [(TokenSyntax, String)])

    func read(of changed: PatternBindingSyntax) -> Read? {
        if mutableLocal?.id == changed.id {
            return (self, [])
        }
        if let expression = `as`(InfixOperatorExprSyntax.self), expression.leftOperand.mutableLocal?.id == changed.id,
           let token = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator,
           ["+", "-", "*"].contains(token.text), expression.rightOperand.is(IntegerLiteralExprSyntax.self) {
            return (expression.leftOperand, [(token, token.text + "(_:_:)")])
        }
        guard let call = `as`(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let reference = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                  call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              reference.text == "print", let argument = call.arguments.onlyElement, argument.label == nil,
              argument.expression.mutableLocal?.id == changed.id else { return nil }
        return (argument.expression, [(reference, "print(_:separator:terminator:)")])
    }

    var declaration: Syntax? {
        guard let token = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(token)
        else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first.map { Syntax($0.syntax) }
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }

    var mutableLocal: PatternBindingSyntax? {
        guard let binding = declaration?.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
              binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.var), variable.attributes.isEmpty,
              variable.modifiers.isEmpty, let scope = variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent,
              scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self) else { return nil }
        return binding
    }
}
