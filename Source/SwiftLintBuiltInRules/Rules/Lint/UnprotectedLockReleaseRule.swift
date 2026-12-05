import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct UnprotectedLockReleaseRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unprotected_lock_release",
        name: "Unprotected Lock Release",
        description: "Release a lock on the error path when invoking a throwing closure",
        rationale: """
            A throwing callback can exit a lock helper before it reaches `unlock()`. Set up `defer` immediately
            after acquiring the lock, or use `withLock`. This rule checks straight-line helpers that acquire a
            Foundation lock, invoke a throwing closure parameter, and release the same lock in consecutive
            statements. A callback can take ordinary numeric, Boolean or String value parameters. Passing the lock
            or another reference can transfer cleanup responsibility. The receiver must be a parameter or an
            immutable local binding. An existing `defer` or a handler that can perform cleanup prevents a diagnostic.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            func run(_ lock: NSLock, body: () throws -> Void) rethrows {
                lock.lock()
                defer { lock.unlock() }
                try body()
            }
            """,
            """
            func run(_ lock: NSLock, body: () throws -> Void) rethrows {
                lock.lock()
                do { try body() } catch { lock.unlock(); throw error }
                lock.unlock()
            }
            """,
            "func run(_ lock: NSLock, body: () -> Void) { lock.lock(); body(); lock.unlock() }",
            """
            func run(_ lock: NSLock, body: (NSLock) throws -> Void) throws {
                lock.lock()
                try body(lock)
                lock.unlock()
            }
            """,
            "func run(_ lock: NSLock, body: () throws -> Void) { lock.lock(); try? body(); lock.unlock() }",
        ]),
        triggeringExamples: #examples([
            """
            func run(_ value: Int, gate: NSLock, body: (Int) throws -> Void) rethrows {
                gate.lock()
                ↓try body(value)
                gate.unlock()
            }
            """,
            """
            func run(_ gate: NSLock, body: () throws -> Void) rethrows {
                gate.lock()
                ↓try body()
                gate.unlock()
            }
            """,
            """
            func run<Value>(_ body: () throws -> Value) rethrows -> Value {
                let gate = Foundation.NSRecursiveLock()
                gate.lock()
                let value = ↓try body()
                gate.unlock()
                return value
            }
            """,
        ])
    )
}

private extension UnprotectedLockReleaseRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard node.signature.effectSpecifiers?.throwsClause?.canThrow == true, let body = node.body else { return }
            let items = Array(body.statements)
            for (index, item) in items.enumerated() {
                // An earlier defer can release the lock indirectly, including through a captured alias.
                if item.item.is(DeferStmtSyntax.self) || item.item.is(IfConfigDeclSyntax.self) {
                    return
                }
                guard index + 2 < items.count,
                      let lock = item.lockBinding(calling: "lock"),
                      let callback = items[index + 1].escapingCallback,
                      items[index + 2].lockBinding(calling: "unlock") == lock else { continue }
                violations.append(callback.positionAfterSkippingLeadingTrivia)
            }
        }
    }
}

private extension CodeBlockItemSyntax {
    func lockBinding(calling name: String) -> SyntaxIdentifier? {
        guard let call = item.as(FunctionCallExprSyntax.self), call.isNullary,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == name,
              let receiver = member.base?.as(DeclReferenceExprSyntax.self),
              let declaration = receiver.localDeclaration else { return nil }
        if let parameter = declaration.as(FunctionParameterSyntax.self), parameter.type.isLockType {
            return parameter.id
        }
        guard let pattern = declaration.as(IdentifierPatternSyntax.self),
              let binding = pattern.parent?.as(PatternBindingSyntax.self),
              binding.parent?.parent?.as(VariableDeclSyntax.self)?.bindingSpecifier.tokenKind == .keyword(.let),
              binding.accessorBlock == nil else { return nil }
        if let type = binding.typeAnnotation?.type {
            return type.isLockType ? binding.id : nil
        }
        guard let initializer = binding.initializer?.value.as(FunctionCallExprSyntax.self), initializer.isNullary,
              isFoundationLock(initializer.calledExpression) else { return nil }
        return binding.id
    }

    var escapingCallback: TryExprSyntax? {
        if let scope = item.as(DoStmtSyntax.self) {
            guard scope.catchClauses.isEmpty || scope.catchClauses.onlyElement?.exitsWithoutCleanup == true else {
                return nil
            }
            return scope.body.statements.onlyElement?.escapingCallback
        }
        let initializer = item.as(VariableDeclSyntax.self)?.bindings.onlyElement?.initializer
        let expression = item.as(ExprSyntax.self) ?? initializer?.value
        guard let attempt = expression?.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let call = attempt.expression.as(FunctionCallExprSyntax.self),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
              let parameter = reference.localDeclaration?.as(FunctionParameterSyntax.self),
              let callback = parameter.type.callbackType, callback.effectSpecifiers?.throwsClause?.canThrow == true,
              call.arguments.isEmpty || call.passesOnlyValues(to: callback) else { return nil }
        return attempt
    }
}

private extension LabeledExprSyntax {
    func isPlainValue(matching type: TypeSyntax) -> Bool {
        guard let scalar = type.standardValueName else { return false }
        if let reference = expression.as(DeclReferenceExprSyntax.self),
           let parameter = reference.localDeclaration?.as(FunctionParameterSyntax.self) {
            return parameter.attributes.isEmpty && parameter.type.standardValueName == scalar
        }
        if scalar == "Bool" {
            return expression.is(BooleanLiteralExprSyntax.self)
        }
        if scalar == "String" {
            guard let literal = expression.as(StringLiteralExprSyntax.self) else { return false }
            return literal.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
        }
        return expression.is(IntegerLiteralExprSyntax.self) ||
            (["Float", "Double"].contains(scalar) && expression.is(FloatLiteralExprSyntax.self))
    }
}

private extension CatchClauseSyntax {
    var exitsWithoutCleanup: Bool {
        guard catchItems.isEmpty, let item = body.statements.onlyElement?.item else { return false }
        if let statement = item.as(ThrowStmtSyntax.self) {
            return statement.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "error"
        }
        if let statement = item.as(ReturnStmtSyntax.self) {
            return statement.expression == nil
        }
        return false
    }
}

private extension FunctionCallExprSyntax {
    func passesOnlyValues(to callback: FunctionTypeSyntax) -> Bool {
        arguments.count == callback.parameters.count && zip(arguments, callback.parameters).allSatisfy {
            $0.isPlainValue(matching: $1.type)
        }
    }

    var isNullary: Bool {
        arguments.isEmpty && trailingClosure == nil && additionalTrailingClosures.isEmpty
    }
}

private extension DeclReferenceExprSyntax {
    var localDeclaration: (any SyntaxProtocol)? {
        guard let identifier = Identifier(baseName),
              case let .fromScope(_, names)? = lookup(identifier).first,
              let name = names.first else { return nil }
        return name.syntax
    }
}

private extension TypeSyntax {
    var standardValueName: String? {
        let spelling = trimmedDescription
        let name = spelling.hasPrefix("Swift.") ? String(spelling.dropFirst("Swift.".count)) : spelling
        let values = [
            "Bool",
            "String",
            "Int",
            "UInt",
            "Int8",
            "Int16",
            "Int32",
            "Int64",
            "UInt8",
            "UInt16",
            "UInt32",
            "UInt64",
            "Float",
            "Double",
        ]
        return values.contains(name) && hasUnshadowedRoot(self) ? name : nil
    }

    var isLockType: Bool {
        let type = `as`(SomeOrAnyTypeSyntax.self)?.constraint ?? self
        return isFoundationLock(type)
    }

    var callbackType: FunctionTypeSyntax? {
        `as`(FunctionTypeSyntax.self) ?? `as`(AttributedTypeSyntax.self)?.baseType.as(FunctionTypeSyntax.self)
    }
}

private extension ThrowsClauseSyntax {
    var canThrow: Bool {
        type?.trimmedDescription != "Never" && type?.trimmedDescription != "Swift.Never"
    }
}

private func isFoundationLock(_ type: some SyntaxProtocol) -> Bool {
    switch type.trimmedDescription {
    case "NSLock", "NSRecursiveLock", "NSCondition", "NSLocking",
         "Foundation.NSLock", "Foundation.NSRecursiveLock", "Foundation.NSCondition", "Foundation.NSLocking": break
    default: return false
    }
    return hasUnshadowedRoot(type)
}

private func hasUnshadowedRoot(_ type: some SyntaxProtocol) -> Bool {
    guard let rootName = type.firstToken(viewMode: .sourceAccurate), let identifier = Identifier(rootName) else {
        return false
    }
    for result in type.lookup(identifier) {
        if !result.names.isEmpty {
            return false
        }
        if case let .lookForMembers(scope) = result,
           let group = scope.asProtocol((any DeclGroupSyntax).self),
           group.memberBlock.members.contains(where: { member in
               member.decl.asProtocol((any NamedDeclSyntax).self)?.name.text == rootName.text
           }) {
            return false
        }
    }
    let topLevel = type.root.as(SourceFileSyntax.self)?.statements
    return topLevel?.contains { $0.item.asProtocol((any NamedDeclSyntax).self)?.name.text == rootName.text } != true
}
