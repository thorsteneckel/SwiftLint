import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct MutableTaskLocalDefaultRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "mutable_task_local_default",
        name: "Mutable Task Local Default",
        description: "Independent tasks share this mutable TaskLocal default instance",
        rationale: """
            A task-local binding has a single default value. Constructing a class instance there makes it available
            by reference to every task that has no override. For state owned by individual tasks, bind a fresh value
            at the task boundary using withValue. Child tasks can inherit that binding.
            The analyzer checks plain value storage and verifies that a nonisolated Sendable closure can mutate it.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            final class State: Sendable { let count = 0 }
            enum Context { @TaskLocal static var state = State() }
            """,
            """
            actor State { var count = 0 }
            enum Context { @TaskLocal static var state = State() }
            """,
            """
            final class State: @unchecked Sendable { var count = 0 }
            enum Context { @TaskLocal static var state: State? }
            """,
        ]),
        triggeringExamples: #examples([
            """
            final class State: @unchecked Sendable { var count = 0 }
            enum Context { @TaskLocal static var state = ↓State() }
            """,
            """
            final class State: @unchecked Sendable { var entries: [Int] = [] }
            enum Context { @TaskLocal static var state: State = ↓.init() }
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.defaults.isNotEmpty, visitor.classes.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.defaults.compactMap { site in
            guard site.attribute.isTaskLocal(in: path, arguments: compilerArguments),
                  let offset = site.constructor.classOffset(in: path, arguments: compilerArguments),
                  let state = visitor.classes[offset], let field = state.writableFields.first,
                  state.permitsMutation(of: field, through: (site.owner, site.property),
                                        types: types, file: file, arguments: compilerArguments)
            else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: site.position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var defaults = [Default]()
        var classes = [Int: UncheckedSendableStorage]()

        override func visitPost(_ node: ClassDeclSyntax) {
            if let state = UncheckedSendableStorage(node) {
                classes[node.name.positionAfterSkippingLeadingTrivia.utf8Offset] = state
            }
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            if let site = Default(node) {
                defaults.append(site)
            }
        }
    }
}

private struct Default {
    let attribute: TokenSyntax
    let constructor: TokenSyntax
    let position: AbsolutePosition
    let owner: String?
    let property: TokenSyntax

    init?(_ node: VariableDeclSyntax) {
        guard node.bindingSpecifier.tokenKind == .keyword(.var),
              let annotation = node.attributes.compactMap({ $0.as(AttributeSyntax.self) }).onlyElement,
              let name = annotation.attributeName.as(IdentifierTypeSyntax.self)?.name ??
                  annotation.attributeName.as(MemberTypeSyntax.self)?.name, name.text == "TaskLocal",
              let binding = node.bindings.onlyElement, binding.accessorBlock == nil,
              let property = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil else { return nil }
        if node.modifiers.contains(keyword: .static) {
            guard let declaration = node.parent?.parent?.as(MemberBlockItemListSyntax.self)?.parent?.parent,
                  declaration.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
                  let name = declaration.asProtocol((any NamedDeclSyntax).self)?.name else { return nil }
            owner = name.text
        } else {
            guard node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true else { return nil }
            owner = nil
        }
        self.property = property
        if let direct = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            constructor = direct.baseName
        } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "init" {
            constructor = member.declName.baseName
        } else {
            return nil
        }
        attribute = name
        position = call.positionAfterSkippingLeadingTrivia
    }
}

private extension TokenSyntax {
    func cursor(in path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let offset = ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset)
        return try? Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
            .sendIfNotDisabled()
    }

    func isTaskLocal(in path: URL, arguments: [String]) -> Bool {
        guard let info = cursor(in: path, arguments: arguments), info["key.is_system"]?.isEqualTo(true) == true,
              let module = info["key.modulename"] as? String, ["Swift", "_Concurrency"].contains(module)
        else { return false }
        return info["key.kind"]?.isEqualTo("source.lang.swift.ref.macro") == true &&
            info["key.name"]?.isEqualTo("TaskLocal()") == true
    }

    func classOffset(in path: URL, arguments: [String]) -> Int? {
        guard let info = cursor(in: path, arguments: arguments), let kind = info["key.kind"] as? String,
              ["source.lang.swift.ref.class", "source.lang.swift.ref.function.constructor"].contains(kind),
              let source = info["key.filepath"] as? String, let field = info["key.offset"] as? Int64,
              source == path.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == path.resolvingSymlinksInPath()
        else { return nil }
        return Int(field)
    }
}
