import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct SelfRetainingMethodCacheRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "self_retaining_method_cache",
        name: "Self-Retaining Method Cache",
        description: "This stored method retains the instance that owns its dictionary",
        rationale: """
            A bound instance method, or a closure that strongly calls back into self, keeps its receiver alive.
            Storing it in that instance's own dictionary creates a retain cycle. Review who owns the function and
            what invocation should do after the owner goes away. The analyzer checks private stored dictionaries
            on final Swift classes and skips observed storage, other receivers and possible cleanup or replacement.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            final class Worker {
                private var cache: [String: () -> Void] = [:]
                func start() { cache["run"] = { [weak self] in self?.run() } }
                func run() {}
            }
            """,
            """
            final class Worker {
                private var cache: [String: () -> Void] = [:]
                func start() { cache["run"] = self.run }
                func stop() { cache.removeAll() }
                func run() {}
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            final class Worker {
                private var cache: [String: () -> Int] = [:]
                func start() { cache["answer"] = self.↓answer }
                func answer() -> Int { 42 }
                func lookup() -> Int? { cache["answer"]?() }
            }
            """,
            """
            final class Worker {
                private var handlers: [String: () -> Void] = [:]
                func start() { self.handlers["run"] = { self.↓run() } }
                func run() {}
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
        guard visitor.sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let stores = visitor.sites.compactMap { site -> (Site, Int)? in
            guard let field = site.verifiedField(types: types, path: path, arguments: compilerArguments)
            else { return nil }
            return (site, field)
        }
        let writes = Set(stores.map(\.0.field.offset))
        return stores.compactMap { site, definition in
            let others = visitor.possibleWrites[site.field.text, default: []].filter { !writes.contains($0.offset) }
            guard others.allSatisfy({ token in
                guard let info = token.cursor(in: path, arguments: compilerArguments) else { return false }
                return info["key.kind"] as? String != "source.lang.swift.ref.var.instance" ||
                    info.localOffset(in: path) != definition
            }) else { return nil }
            let owner = site.owner.name.text
            let reason = "'self.\(site.field.text)' retains '\(site.method.text)', which retains this '\(owner)'"
            let location = Location(file: file, position: site.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()
        var possibleWrites = [String: [TokenSyntax]]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            let member = node.parent?.as(MemberAccessExprSyntax.self)
            let selected = member.flatMap { $0.declName.id == node.id ? Syntax($0) : nil } ?? Syntax(node)
            if let subscriptCall = selected.parent?.as(SubscriptCallExprSyntax.self),
               subscriptCall.calledExpression.id == selected.id, subscriptCall.isReadOnlyUse {
                return
            }
            possibleWrites[node.baseName.text, default: []].append(node.baseName)
        }
    }
}

private struct Site {
    let owner: ClassDeclSyntax
    let field: TokenSyntax
    let method: TokenSyntax
    let target: SubscriptCallExprSyntax

    init?(_ assignment: InfixOperatorExprSyntax) {
        guard assignment.operator.is(AssignmentExprSyntax.self),
              let target = assignment.leftOperand.as(SubscriptCallExprSyntax.self),
              let key = target.arguments.onlyElement, key.label == nil,
              key.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil,
              let field = target.calledExpression.ownMember,
              let owner = assignment.enclosingOwner, owner.attributes.isEmpty, owner.inheritanceClause == nil,
              owner.modifiers.contains(keyword: .final) else { return nil }
        let value = assignment.rightOperand
        if let closure = value.as(ClosureExprSyntax.self) {
            guard closure.hasStrongSelfCapture, let statement = closure.statements.onlyElement,
                  let expr = statement.item.as(ReturnStmtSyntax.self)?.expression ?? statement.item.as(ExprSyntax.self),
                  let call = expr.as(FunctionCallExprSyntax.self), call.arguments.isEmpty, call.trailingClosure == nil,
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { return nil }
            method = member.declName.baseName
        } else {
            guard let reference = value.ownMember else { return nil }
            method = reference
        }
        self.owner = owner
        self.field = field
        self.target = target
    }

    func verifiedField(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Int? {
        guard types[target.calledExpression]?.hasPrefix("Swift.Dictionary<Swift.String, ") == true,
              let key = target.arguments.onlyElement, types[key.expression] == "Swift.String",
              let selected = target.leftSquare.cursor(in: path, arguments: arguments),
              selected["key.is_system"]?.isEqualTo(true) == true,
              selected["key.usr"]?.isEqualTo("s:SDyq_Sgxcip") == true,
              let fieldInfo = field.cursor(in: path, arguments: arguments),
              fieldInfo["key.kind"]?.isEqualTo("source.lang.swift.ref.var.instance") == true,
              let declaration = fieldInfo.localOffset(in: path),
              let methodInfo = method.cursor(in: path, arguments: arguments),
              methodInfo["key.kind"]?.isEqualTo("source.lang.swift.ref.function.method.instance") == true,
              let function = methodInfo.localOffset(in: path) else { return nil }
        var storage = false
        var operation = false
        for member in owner.memberBlock.members {
            if let property = member.decl.as(VariableDeclSyntax.self), property.isPlainCache(at: declaration) {
                storage = true
            }
            if member.decl.as(FunctionDeclSyntax.self)?.name.offset == function {
                operation = true
            }
        }
        return storage && operation ? declaration : nil
    }
}

private extension SyntaxProtocol {
    var enclosingOwner: ClassDeclSyntax? {
        var ancestor = parent
        while let node = ancestor {
            if let type = node.as(ClassDeclSyntax.self) {
                return type
            }
            if node.is(ClosureExprSyntax.self) || node.is(StructDeclSyntax.self) || node.is(ActorDeclSyntax.self) ||
                node.is(EnumDeclSyntax.self) || node.is(ExtensionDeclSyntax.self) {
                return nil
            }
            ancestor = node.parent
        }
        return nil
    }
}

private extension ExprSyntax {
    var ownMember: TokenSyntax? {
        if let reference = `as`(DeclReferenceExprSyntax.self) {
            return reference.baseName
        }
        guard let member = `as`(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { return nil }
        return member.declName.baseName
    }
}

private extension VariableDeclSyntax {
    func isPlainCache(at offset: Int) -> Bool {
        guard attributes.isEmpty, modifiers.map(\.name.text) == ["private"], modifiers.first?.detail == nil,
              bindingSpecifier.text == "var", let binding = bindings.onlyElement, binding.accessorBlock == nil,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.offset == offset,
              let dictionary = binding.typeAnnotation?.type.as(DictionaryTypeSyntax.self) else { return false }
        return dictionary.value.is(FunctionTypeSyntax.self)
    }
}

private extension ClosureExprSyntax {
    var hasStrongSelfCapture: Bool {
        guard let signature else { return true }
        guard signature.attributes.isEmpty, signature.parameterClause == nil, signature.effectSpecifiers == nil,
              signature.returnClause == nil, let item = signature.capture?.items.onlyElement else { return false }
        return item.tokens(viewMode: .sourceAccurate).map(\.tokenKind) == [.keyword(.self)]
    }
}

private extension SubscriptCallExprSyntax {
    var isReadOnlyUse: Bool {
        if parent?.is(ReturnStmtSyntax.self) == true || parent?.is(InitializerClauseSyntax.self) == true {
            return true
        }
        let selected = parent?.as(OptionalChainingExprSyntax.self).map(Syntax.init) ??
            parent?.as(ForceUnwrapExprSyntax.self).map(Syntax.init)
        guard let selected, let call = selected.parent?.as(FunctionCallExprSyntax.self) else { return false }
        return call.calledExpression.id == selected.id
    }
}

private extension TokenSyntax {
    var offset: Int { positionAfterSkippingLeadingTrivia.utf8Offset }

    func cursor(in file: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(offset), arguments: arguments
        ).sendIfNotDisabled()
    }
}

private extension Dictionary where Key == String, Value == any SourceKitRepresentable {
    func localOffset(in file: URL) -> Int? {
        guard let offset = self["key.offset"] as? Int64, let source = self["key.filepath"] as? String,
              source == file.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == file.resolvingSymlinksInPath()
        else { return nil }
        return Int(offset)
    }
}
