import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct TrivialPrivateAccessorMethodsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "trivial_private_accessor_methods",
        name: "Trivial Private Accessor Methods",
        description: "Use a property for a private method that only reads or writes its corresponding stored value",
        rationale: """
            A private, synchronous get or set method that just forwards a stored field can use Swift property access.
            Keep the intended getter and setter visibility. The analyzer checks the field and the parameter
            references, and excludes computed or observed storage, protocol conformances and methods used as closures.
            Methods that do additional work may deserve a name that communicates their cost.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            struct State {
                private var name = ""
                func getName() -> String { name }
            }
            """,
            """
            struct State {
                private var name: String { "cached" }
                private func getName() -> String { name }
            }
            """,
            """
            struct State {
                private var name: String = ""
                private func getName() -> String { name }
                func reader() -> () -> String { getName }
            }
            """,
            """
            struct State {
                private var name: String = "" { didSet { print(name) } }
                private mutating func setName(_ value: String) { name = value }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            struct State {
                private let name: String
                private func ↓getName() -> String { name }
            }
            """,
            """
            final class State {
                private var _count: Int = 0
                private func ↓getCount() -> Int { return self._count }
                private func ↓setCount(_ value: Int) { self._count = value }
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
        return visitor.sites.compactMap { site in
            guard !visitor.conformingExtensions.contains(site.type),
                  site.resolves(in: path, arguments: compilerArguments,
                                nonCalls: visitor.nonCalls[site.method.text, default: []]) else { return nil }
            let location = Location(file: file, position: site.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()
        var nonCalls = [String: [TokenSyntax]]()
        var conformingExtensions = Set<String>()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }

        override func visitPost(_ node: ExtensionDeclSyntax) {
            guard node.inheritanceClause != nil,
                  let name = node.extendedType.as(IdentifierTypeSyntax.self)?.name ??
                      node.extendedType.as(MemberTypeSyntax.self)?.name else { return }
            conformingExtensions.insert(name.text)
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            let name = node.baseName.text
            guard name.hasPrefix("get") || name.hasPrefix("set") else { return }
            let member = node.parent?.as(MemberAccessExprSyntax.self)
            let expression = member.flatMap { $0.declName.id == node.id ? Syntax($0) : nil } ?? Syntax(node)
            if let call = expression.parent?.as(FunctionCallExprSyntax.self),
               call.calledExpression.id == expression.id {
                return
            }
            nonCalls[name, default: []].append(node.baseName)
        }
    }
}

private struct Field {
    let name: TokenSyntax
    let type: TypeSyntax
    let mutable: Bool

    init?(_ member: MemberBlockItemSyntax) {
        guard let declaration = member.decl.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
              declaration.modifiers.map(\.name.text) == ["private"], declaration.modifiers.first?.detail == nil,
              let binding = declaration.bindings.onlyElement, binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let type = binding.typeAnnotation?.type else { return nil }
        self.name = name
        self.type = type
        mutable = declaration.bindingSpecifier.text == "var"
    }
}

private struct Site {
    let type: String
    let method: TokenSyntax
    let field: (use: TokenSyntax, declaration: TokenSyntax)
    let parameter: (use: TokenSyntax, declaration: TokenSyntax)?

    init?(_ function: FunctionDeclSyntax) {
        let modifiers = function.modifiers.map(\.name.text)
        guard function.attributes.isEmpty, modifiers.contains("private"),
              modifiers.allSatisfy({ ["private", "mutating"].contains($0) }), function.genericParameterClause == nil,
              function.genericWhereClause == nil, function.signature.effectSpecifiers == nil,
              let body = function.body?.statements.onlyElement,
              let block = function.parent?.parent?.parent?.as(MemberBlockSyntax.self),
              let owner = block.ownerName else { return nil }
        let name = function.name.text
        let suffix = name.dropFirst(3)
        guard suffix.first?.isUppercase == true else { return nil }
        let fields = block.members.compactMap(Field.init)
        let use: TokenSyntax
        let valueType: TypeSyntax
        if name.hasPrefix("get") {
            guard function.signature.parameterClause.parameters.isEmpty, !modifiers.contains("mutating"),
                  let declared = function.signature.returnClause?.type,
                  let expr = body.item.as(ReturnStmtSyntax.self)?.expression ?? body.item.as(ExprSyntax.self),
                  let token = expr.fieldReference else { return nil }
            use = token
            valueType = declared
            parameter = nil
        } else if name.hasPrefix("set") {
            guard function.signature.returnClause == nil,
                  let arg = function.signature.parameterClause.parameters.onlyElement,
                  arg.attributes.isEmpty, arg.modifiers.isEmpty, arg.ellipsis == nil, arg.defaultValue == nil,
                  let assignment = body.item.as(InfixOperatorExprSyntax.self),
                  assignment.operator.is(AssignmentExprSyntax.self),
                  let token = assignment.leftOperand.fieldReference,
                  let rhs = assignment.rightOperand.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
            let local = arg.secondName ?? arg.firstName
            guard local.text == rhs.text else { return nil }
            use = token
            valueType = arg.type
            parameter = (rhs, local)
        } else {
            return nil
        }
        guard let stored = fields.first(where: { $0.name.text == use.text }), parameter == nil || stored.mutable,
              stored.type.trimmedDescription == valueType.trimmedDescription else { return nil }
        let property = use.text.hasPrefix("_") ? use.text.dropFirst() : use.text[...]
        guard property.lowercased() == suffix.lowercased() else { return nil }
        type = owner
        method = function.name
        field = (use, stored.name)
    }

    func resolves(in path: URL, arguments: [String], nonCalls: [TokenSyntax]) -> Bool {
        guard field.use.declarationOffset(in: path, arguments: arguments) == field.declaration.offset
        else { return false }
        if let parameter,
           parameter.use.declarationOffset(in: path, arguments: arguments) != parameter.declaration.offset {
            return false
        }
        return nonCalls.allSatisfy { use in
            guard let declaration = use.declarationOffset(in: path, arguments: arguments) else { return false }
            return declaration != method.offset
        }
    }
}

private extension MemberBlockSyntax {
    var ownerName: String? {
        if let value = parent?.as(StructDeclSyntax.self), value.attributes.isEmpty, value.inheritanceClause == nil {
            return value.name.text
        }
        if let reference = parent?.as(ClassDeclSyntax.self), reference.attributes.isEmpty,
           reference.inheritanceClause == nil, reference.modifiers.contains(keyword: .final) {
            return reference.name.text
        }
        return nil
    }
}

private extension ExprSyntax {
    var fieldReference: TokenSyntax? {
        if let local = `as`(DeclReferenceExprSyntax.self) {
            return local.baseName
        }
        guard let member = `as`(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { return nil }
        return member.declName.baseName
    }
}

private extension TokenSyntax {
    var offset: Int { positionAfterSkippingLeadingTrivia.utf8Offset }

    func declarationOffset(in file: URL, arguments: [String]) -> Int? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(offset), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let source = info["key.filepath"] as? String,
              let declaration = info["key.offset"] as? Int64,
              source == file.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == file.resolvingSymlinksInPath()
        else { return nil }
        return Int(declaration)
    }
}
