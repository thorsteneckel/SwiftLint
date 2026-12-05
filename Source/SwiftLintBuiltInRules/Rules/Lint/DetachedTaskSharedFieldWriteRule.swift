import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DetachedTaskSharedFieldWriteRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "detached_task_shared_field_write",
        name: "Detached Task Shared Field Write",
        description: "These detached tasks can write the same shared field concurrently",
        rationale: """
            Static storage belongs to the type, so starting a second detached task can overlap with a write
            in the first. The analyzer resolves consecutive launches and both destinations. It checks simple writes to
            an unsafe nonisolated static variable or a directly writable field of a static unchecked Sendable instance.
            Waiting for completion, isolating the writes or giving each task its own state changes this pattern.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            enum Shared { nonisolated(unsafe) static var count = 0 }
            func f() async {
                let first = Task.detached { Shared.count += 1 }
                await first.value
                Task.detached { Shared.count += 1 }
            }
            """,
            """
            enum Shared { nonisolated(unsafe) static var count = 0 }
            func f() async {
                await Task.detached { Shared.count += 1 }.value
                Task.detached { Shared.count += 1 }
            }
            """,
            """
            final class State: @unchecked Sendable { var count = 0 }
            enum Shared { static let first = State(); static let second = State() }
            func f() {
                Task.detached { Shared.first.count = 1 }
                Task.detached { Shared.second.count = 2 }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            final class State: @unchecked Sendable { var count = 0 }
            enum Shared { static let state = State() }
            func f() {
                Task.detached { Shared.state.count += 1 }
                Task.detached { Shared.state.↓count = 2 }
            }
            """,
            """
            enum Shared { nonisolated(unsafe) static var count = 0 }
            func f() {
                Task.detached { Shared.count = 1 }
                Task.detached { Shared.↓count = 2 }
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
        guard visitor.pairs.isNotEmpty, visitor.storage.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.pairs.compactMap { first, second in
            guard let before = first.destination(types: types, path: path, arguments: compilerArguments),
                  let after = second.destination(types: types, path: path, arguments: compilerArguments),
                  before == after,
                  let shared = visitor.storage[after.property], shared.ownerOffset == after.owner,
                  shared.permitsWrite(to: after.field, classes: visitor.classes, types: types,
                                      file: file, arguments: compilerArguments) else { return nil }
            let position = (second.field ?? second.property).positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var pairs = [(Write, Write)]()
        var storage = [Int: StaticStorage]()
        var classes = [Int: UncheckedSendableStorage]()

        override func visitPost(_ node: ClassDeclSyntax) {
            if let state = UncheckedSendableStorage(node) {
                classes[node.name.positionAfterSkippingLeadingTrivia.utf8Offset] = state
            }
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            if let shared = StaticStorage(node) {
                storage[shared.name.positionAfterSkippingLeadingTrivia.utf8Offset] = shared
            }
        }

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            var previous: Write?
            for item in node {
                let current = Write(item)
                if let previous, let current {
                    pairs.append((previous, current))
                }
                previous = current
            }
        }
    }
}

private struct StaticStorage {
    let owner: TokenSyntax
    let name: TokenSyntax
    let constructor: TokenSyntax?

    var ownerOffset: Int { owner.positionAfterSkippingLeadingTrivia.utf8Offset }

    init?(_ variable: VariableDeclSyntax) {
        guard variable.modifiers.contains(keyword: .static), variable.attributes.isEmpty,
              let container = variable.parent?.parent?.as(MemberBlockItemListSyntax.self)?.parent?.parent,
              container.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
              let owner = container.asProtocol((any NamedDeclSyntax).self)?.name,
              let binding = variable.bindings.onlyElement, binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { return nil }
        if variable.bindingSpecifier.tokenKind == .keyword(.let),
           let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
           call.trailingClosure == nil {
            if let initializer = call.calledExpression.as(DeclReferenceExprSyntax.self) {
                constructor = initializer.baseName
            } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                      member.declName.baseName.text == "init" {
                constructor = member.declName.baseName
            } else {
                return nil
            }
        } else if variable.bindingSpecifier.tokenKind == .keyword(.var), variable.modifiers.contains(where: {
            $0.name.tokenKind == .keyword(.nonisolated) && $0.detail?.detail.text == "unsafe"
        }) {
            constructor = nil
        } else {
            return nil
        }
        self.owner = owner
        self.name = name
    }

    func permitsWrite(
        to offset: Int?,
        classes: [Int: UncheckedSendableStorage],
        types: SourceKitExpressionTypes,
        file: SwiftLintFile,
        arguments: [String]
    ) -> Bool {
        guard let constructor else { return offset == nil }
        guard let offset, let path = file.path,
              let reference = constructor.declaration(kinds: ["class", "function.constructor"], path: path,
                                                      arguments: arguments),
              let state = classes[reference],
              let field = state.writableFields.first(where: {
                  $0.positionAfterSkippingLeadingTrivia.utf8Offset == offset
              })
        else { return false }
        return state.permitsMutation(
            of: field, through: (owner.text, name), types: types, file: file, arguments: arguments
        )
    }
}

private struct Write {
    struct Destination: Equatable {
        let owner: Int
        let property: Int
        let field: Int?
    }

    let task: TokenSyntax
    let detached: TokenSyntax
    let owner: TokenSyntax
    let property: TokenSyntax
    let field: TokenSyntax?
    let target: ExprSyntax
    let value: ExprSyntax
    let operation: TokenSyntax?

    init?(_ item: CodeBlockItemSyntax) {
        guard let call = item.taskLaunch, call.arguments.isEmpty, call.additionalTrailingClosures.isEmpty,
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "detached",
              let type = method.base?.as(DeclReferenceExprSyntax.self)?.baseName ??
                  method.base?.as(MemberAccessExprSyntax.self)?.declName.baseName, type.text == "Task",
              let closure = call.trailingClosure, closure.signature == nil,
              let write = closure.statements.onlyElement?.item.as(InfixOperatorExprSyntax.self),
              let member = write.leftOperand.as(MemberAccessExprSyntax.self), write.rightOperand.isScalarLiteral
        else { return nil }
        if write.operator.is(AssignmentExprSyntax.self) {
            operation = nil
        } else if let update = write.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["+=", "-="].contains(update.text) {
            operation = update
        } else {
            return nil
        }
        if let container = member.base?.as(DeclReferenceExprSyntax.self) {
            owner = container.baseName
            property = member.declName.baseName
            field = nil
        } else if let shared = member.base?.as(MemberAccessExprSyntax.self),
                  let container = shared.base?.as(DeclReferenceExprSyntax.self) {
            owner = container.baseName
            property = shared.declName.baseName
            field = member.declName.baseName
        } else {
            return nil
        }
        task = type
        detached = method.declName.baseName
        target = write.leftOperand
        value = write.rightOperand
    }

    func destination(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Destination? {
        guard let scalar = types[target], Self.scalars.contains(scalar), types[value] == scalar,
              task.isConcurrencySymbol(kind: "struct", named: ["Task"], path: path, arguments: arguments),
              detached.isConcurrencySymbol(kind: "function.method.static", named: [
                  "detached(priority:operation:)",
                  "detached(name:priority:operation:)",
              ], path: path, arguments: arguments),
              let container = owner.declaration(kinds: ["enum", "struct", "class"], path: path, arguments: arguments),
              let storage = property.declaration(kinds: ["var.static"], path: path, arguments: arguments)
        else { return nil }
        if let operation,
           !operation.refersToStandardLibrarySymbol(named: operation.text + "(_:_:)", in: path,
                                                    compilerArguments: arguments) {
            return nil
        }
        if let field {
            guard let member = field.declaration(kinds: ["var.instance"], path: path, arguments: arguments)
            else { return nil }
            return Destination(owner: container, property: storage, field: member)
        }
        return Destination(owner: container, property: storage, field: nil)
    }

    private static let scalars: Set<String> = [
        "Swift.Bool",
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.Int128",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
        "Swift.UInt128",
        "Swift.Float16",
        "Swift.Float",
        "Swift.Double",
        "Swift.Float80",
    ]
}

private extension CodeBlockItemSyntax {
    var taskLaunch: FunctionCallExprSyntax? {
        if let call = item.as(FunctionCallExprSyntax.self) {
            return call
        }
        if let variable = item.as(VariableDeclSyntax.self), variable.attributes.isEmpty, variable.modifiers.isEmpty,
           let binding = variable.bindings.onlyElement, binding.accessorBlock == nil {
            return binding.initializer?.value.as(FunctionCallExprSyntax.self)
        }
        guard let expression = item.as(InfixOperatorExprSyntax.self), expression.operator.is(AssignmentExprSyntax.self),
              expression.leftOperand.is(DiscardAssignmentExprSyntax.self) else { return nil }
        return expression.rightOperand.as(FunctionCallExprSyntax.self)
    }
}

private extension ExprSyntax {
    var isScalarLiteral: Bool {
        `is`(IntegerLiteralExprSyntax.self) || `is`(FloatLiteralExprSyntax.self) || `is`(BooleanLiteralExprSyntax.self)
    }
}

private extension TokenSyntax {
    func cursor(in path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let offset = ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset)
        return try? Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
            .sendIfNotDisabled()
    }

    func declaration(kinds: Set<String>, path: URL, arguments: [String]) -> Int? {
        guard let info = cursor(in: path, arguments: arguments), let kind = info["key.kind"] as? String,
              kinds.contains(where: { kind == "source.lang.swift.ref." + $0 }),
              let source = info["key.filepath"] as? String, let field = info["key.offset"] as? Int64,
              source == path.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == path.resolvingSymlinksInPath()
        else { return nil }
        return Int(field)
    }

    func isConcurrencySymbol(kind: String, named names: Set<String>, path: URL, arguments: [String]) -> Bool {
        guard let info = cursor(in: path, arguments: arguments), info["key.is_system"]?.isEqualTo(true) == true,
              info["key.kind"]?.isEqualTo("source.lang.swift.ref." + kind) == true,
              let module = info["key.modulename"] as? String, ["Swift", "_Concurrency"].contains(module),
              let name = info["key.name"] as? String else { return false }
        return names.contains(name)
    }
}
