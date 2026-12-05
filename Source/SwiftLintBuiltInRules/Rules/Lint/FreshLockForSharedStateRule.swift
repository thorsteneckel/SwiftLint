import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FreshLockForSharedStateRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "fresh_lock_for_shared_state",
        name: "Fresh Lock for Shared State",
        description: "Each parallel iteration creates a separate lock for the same stored property",
        rationale: """
            NSLock and NSRecursiveLock synchronize only threads that use the same lock instance. A new lock per
            iteration cannot protect a shared counter. Store one lock with its state or isolate the mutation.
            This analyzer checks concurrentPerform with multiple iterations, a captured final unchecked Sendable
            object and a standard integer counter. It verifies the counter, lock and scheduling API with SourceKit.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Dispatch
            import Foundation
            final class Counter: @unchecked Sendable { var value = 0 }
            func add(_ counter: Counter) {
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: 4) { _ in
                    lock.withLock { counter.value += 1 }
                }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Dispatch
            import Foundation
            final class Counter: @unchecked Sendable { var value = 0 }
            func add(_ counter: Counter) {
                DispatchQueue.concurrentPerform(iterations: 4) { _ in
                    ↓NSLock().withLock { counter.value += 1 }
                }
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.candidates.isNotEmpty, visitor.fields.isNotEmpty else { return [] }
        let strict = compilerArguments.filter { $0 != "-suppress-warnings" } +
            ["-strict-concurrency=complete", "-warnings-as-errors"]
        guard path.passesSourceKitTypeChecking(compilerArguments: strict) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard candidate.matches(file: file, path: path, arguments: compilerArguments,
                                    fields: visitor.fields, types: types) else { return nil }
            let position = candidate.lock.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [ParallelMutation]()
        var fields = [Int: TokenSyntax]()

        override func visitPost(_ node: ClassDeclSyntax) {
            guard let storage = UncheckedSendableStorage(node),
                  let sendable = node.inheritanceClause?.lastToken(viewMode: .sourceAccurate) else { return }
            for field in storage.writableFields {
                fields[field.positionAfterSkippingLeadingTrivia.utf8Offset] = sendable
            }
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let candidate = ParallelMutation(node) {
                candidates.append(candidate)
            }
        }
    }
}

private struct ParallelMutation {
    let queue: TokenSyntax
    let perform: TokenSyntax
    let closureStart: Int
    let lock: TokenSyntax
    let allocation: FunctionCallExprSyntax
    let withLock: TokenSyntax
    let localLock: (definition: TokenSyntax, use: TokenSyntax)?
    let object: TokenSyntax
    let field: MemberAccessExprSyntax
    let update: TokenSyntax

    init?(_ call: FunctionCallExprSyntax) {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "concurrentPerform",
              let type = member.base?.lastToken(viewMode: .sourceAccurate), type.text == "DispatchQueue",
              let iterations = call.arguments.onlyElement, iterations.label?.text == "iterations",
              let count = iterations.expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue, count > 1,
              let closure = call.trailingClosure, closure.signature?.capture == nil,
              call.additionalTrailingClosures.isEmpty, let body = LockBody(closure),
              let critical = body.call.trailingClosure, critical.signature == nil,
              let operation = critical.statements.onlyElement?.item.as(InfixOperatorExprSyntax.self),
              let token = operation.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["+=", "-=", "&+=", "&-="].contains(token.text),
              let delta = operation.rightOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue, delta > 0,
              let field = operation.leftOperand.as(MemberAccessExprSyntax.self),
              let object = field.base?.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
        queue = type
        perform = member.declName.baseName
        closureStart = closure.positionAfterSkippingLeadingTrivia.utf8Offset
        lock = body.lock
        allocation = body.allocation
        withLock = body.withLock
        localLock = body.localLock
        self.object = object
        self.field = field
        update = token
    }

    func matches(
        file: SwiftLintFile, path: URL, arguments: [String], fields: [Int: TokenSyntax], types: SourceKitExpressionTypes
    ) -> Bool {
        let foundation: Set<String> = ["Foundation", "Foundation.NSLock"]
        guard types[allocation] == "Foundation." + lock.text,
              let integer = types[field], Self.integers.contains(integer),
              let offset = field.declName.baseName.definition("instance", path: path, arguments: arguments),
              let sendable = fields[offset],
              let owner = object.definition("local", path: path, arguments: arguments), owner < closureStart,
              object.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments),
              sendable.refersToStandardLibrarySymbol(named: "Sendable", in: path, compilerArguments: arguments),
              update.refersToStandardLibrarySymbol(named: update.text + "(_:_:)", in: path,
                                                   compilerArguments: arguments),
              queue.refersToSystemSymbol(named: "DispatchQueue", inModules: ["Dispatch"], in: path,
                                         compilerArguments: arguments),
              perform.refersToSystemSymbol(named: "concurrentPerform(iterations:execute:)", inModules: ["Dispatch"],
                                           in: path, compilerArguments: arguments),
              lock.refersToSystemSymbol(named: lock.text, inModules: foundation, in: path,
                                        compilerArguments: arguments),
              withLock.refersToSystemSymbol(named: "withLock(_:)", inModules: foundation, in: path,
                                            compilerArguments: arguments) else { return false }
        guard let localLock else { return true }
        return localLock.use.definition("local", path: path, arguments: arguments) ==
            localLock.definition.positionAfterSkippingLeadingTrivia.utf8Offset
    }

    private static let integers: Set<String> = [
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
    ]
}

private struct LockBody {
    let call: FunctionCallExprSyntax
    let lock: TokenSyntax
    let allocation: FunctionCallExprSyntax
    let withLock: TokenSyntax
    let localLock: (definition: TokenSyntax, use: TokenSyntax)?

    init?(_ closure: ClosureExprSyntax) {
        let statements = closure.statements
        guard let call = statements.last?.item.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.additionalTrailingClosures.isEmpty,
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "withLock", let receiver = method.base else { return nil }
        let allocation: FunctionCallExprSyntax
        if statements.count == 1, let direct = receiver.as(FunctionCallExprSyntax.self) {
            allocation = direct
            localLock = nil
        } else {
            guard statements.count == 2, let decl = statements.first?.item.as(VariableDeclSyntax.self),
                  decl.bindingSpecifier.text == "let", decl.attributes.isEmpty, decl.modifiers.isEmpty,
                  let binding = decl.bindings.onlyElement, binding.accessorBlock == nil,
                  let definition = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let initial = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                  let use = receiver.as(DeclReferenceExprSyntax.self)?.baseName, use.text == definition.text
            else { return nil }
            allocation = initial
            localLock = (definition, use)
        }
        guard allocation.arguments.isEmpty, allocation.trailingClosure == nil,
              let name = allocation.calledExpression.lastToken(viewMode: .sourceAccurate),
              ["NSLock", "NSRecursiveLock"].contains(name.text) else { return nil }
        self.call = call
        withLock = method.declName.baseName
        self.allocation = allocation
        lock = name
    }
}

private extension TokenSyntax {
    func definition(_ kind: String, path: URL, arguments: [String]) -> Int? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.var." + kind) == true,
              path.matchesSourceKitFilePath(info["key.filepath"] as? String), let offset = info["key.offset"] as? Int64
        else { return nil }
        return Int(offset)
    }
}
