import Foundation
import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct RedundantInitializerNilCheckRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_initializer_nil_check",
        name: "Redundant Initializer Nil Check",
        description: "This stored optional is still nil when the initializer checks it",
        rationale: """
            A stored variable declared with `T?` starts as nil unless its declaration supplies a value.
            In a direct initializer, checking it for nil before assigning the first value adds an unnecessary branch.
            The analyzer checks preceding scalar assignments and resolves the property references and operator.
            Other initialization paths, observable storage and delegated initialization can supply an earlier value.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            struct Item {
                var count: Int? = 1
                init(_ next: Int) { if count == nil { count = next } }
            }
            """,
            """
            struct Item {
                var count: Int?
                init(_ next: Int, _ useDefault: Bool) {
                    if useDefault { count = 1 }
                    if count == nil { count = next }
                }
            }
            """,
            """
            struct Item {
                var count: Int?
                init(_ count: Int?) { self.count = count ?? 3 }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            struct Item {
                var count: Optional<Int>
                init(_ next: Int) {
                    count = nil
                    if nil ↓== count { count = next }
                }
            }
            """,
            """
            struct Item {
                var count: Int?
                init(_ next: Int) { if count ↓== nil { self.count = next } }
            }
            """,
            """
            final class Item {
                var first = false
                var count: Int?
                init(_ next: Int) {
                    first = true
                    count = self.count ↓?? next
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
        let sites = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.sites)
        guard sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return sites.compactMap { site in
            guard site.isInitiallyNil(types: types, path: path, arguments: compilerArguments) else { return nil }
            let position = site.operation.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()

        override func visitPost(_ node: InitializerDeclSyntax) {
            guard node.attributes.isEmpty, !node.modifiers.contains(keyword: .convenience), let body = node.body,
                  !body.hasError, let fields = node.initialStoredFields, fields.isNotEmpty else { return }
            var previous = [Assignment]()
            for item in body.statements {
                if let site = Site(item: item, previous: previous, fields: fields) {
                    sites.append(site)
                    return
                }
                guard let write = Assignment(item.item), write.value.isSimpleInput else { return }
                previous.append(write)
            }
        }
    }
}

private extension InitializerDeclSyntax {
    var initialStoredFields: [Int: Bool]? {
        guard let owner = parent?.parent?.as(MemberBlockItemListSyntax.self)?.parent?.parent else { return nil }
        let members: MemberBlockItemListSyntax
        if let value = owner.as(StructDeclSyntax.self), value.attributes.isEmpty {
            members = value.memberBlock.members
        } else if let value = owner.as(ClassDeclSyntax.self), value.attributes.isEmpty,
                  value.inheritanceClause == nil, value.modifiers.contains(keyword: .final) {
            members = value.memberBlock.members
        } else {
            return nil
        }
        var fields = [Int: Bool]()
        for member in members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  variable.bindingSpecifier.tokenKind == .keyword(.var), variable.attributes.isEmpty,
                  variable.modifiers.allSatisfy({ ["private", "fileprivate", "internal", "package", "public"]
                          .contains($0.name.text)
                  }) else { continue }
            for binding in variable.bindings where binding.accessorBlock == nil {
                if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier {
                    let type = binding.typeAnnotation?.type
                    let implicitNil = type?.is(OptionalTypeSyntax.self) == true ||
                        type?.is(ImplicitlyUnwrappedOptionalTypeSyntax.self) == true
                    fields[name.positionAfterSkippingLeadingTrivia.utf8Offset] =
                        binding.initializer.map { $0.value.is(NilLiteralExprSyntax.self) } ?? implicitNil
                }
            }
        }
        return fields
    }
}

private struct Assignment {
    let target: ExprSyntax
    let value: ExprSyntax

    init?(_ syntax: some SyntaxProtocol) {
        guard let expression = syntax.as(InfixOperatorExprSyntax.self),
              expression.operator.is(AssignmentExprSyntax.self),
              expression.leftOperand.fieldName != nil else { return nil }
        target = expression.leftOperand
        value = expression.rightOperand
    }
}

private struct Site {
    let read: ExprSyntax
    let write: Assignment
    let operation: TokenSyntax
    let fallback: ExprSyntax?
    let previous: [Assignment]
    let fields: [Int: Bool]

    init?(item: CodeBlockItemSyntax, previous: [Assignment], fields: [Int: Bool]) {
        if let branch = item.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self),
           branch.elseBody == nil,
           let test = branch.conditions.onlyElement?.condition.as(InfixOperatorExprSyntax.self),
           let token = test.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "==",
           let statement = branch.body.statements.onlyElement, let write = Assignment(statement.item) {
            if test.leftOperand.is(NilLiteralExprSyntax.self) {
                read = test.rightOperand
            } else if test.rightOperand.is(NilLiteralExprSyntax.self) {
                read = test.leftOperand
            } else {
                return nil
            }
            self.write = write
            operation = token
            fallback = nil
        } else if let write = Assignment(item.item), let test = write.value.as(InfixOperatorExprSyntax.self),
                  let token = test.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "??",
                  test.rightOperand.isSimpleInput {
            read = test.leftOperand
            self.write = write
            operation = token
            fallback = test.rightOperand
        } else {
            return nil
        }
        guard read.fieldName != nil else { return nil }
        self.previous = previous
        self.fields = fields
    }

    func isInitiallyNil(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard let type = types[read], type.hasPrefix("Swift.Optional<"),
              let target = read.fieldName?.storedField(in: path, arguments: arguments),
              var empty = fields[target],
              write.target.fieldName?.storedField(in: path, arguments: arguments) == target,
              operation.refersToStandardLibrarySymbol(
                  named: operation.text + "(_:_:)", in: path, compilerArguments: arguments
              ) else { return false }
        if let fallback {
            guard let scalar = types[fallback], Self.scalars.contains(scalar),
                  type == "Swift.Optional<\(scalar)>" else { return false }
        }
        for assignment in previous {
            guard let field = assignment.target.fieldName?.storedField(in: path, arguments: arguments),
                  fields[field] != nil, let type = types[assignment.target] else { return false }
            let nilValue = assignment.value.is(NilLiteralExprSyntax.self)
            if field == target, nilValue {
                empty = true
                continue
            }
            guard Self.scalars.contains(type) || Self.scalars.contains(where: { type == "Swift.Optional<\($0)>" })
            else { return false }
            if field == target {
                empty = false
            }
        }
        return empty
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
        "Swift.String",
    ]
}

private extension ExprSyntax {
    var fieldName: TokenSyntax? {
        if let name = `as`(DeclReferenceExprSyntax.self) {
            return name.baseName
        }
        guard let member = `as`(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self)
        else { return nil }
        return member.declName.baseName
    }

    var isSimpleInput: Bool {
        if `is`(NilLiteralExprSyntax.self) || `is`(IntegerLiteralExprSyntax.self) ||
            `is`(FloatLiteralExprSyntax.self) || `is`(BooleanLiteralExprSyntax.self) ||
            `as`(StringLiteralExprSyntax.self)?.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }) == true {
            return true
        }
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return false }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                guard let parameter = names.first?.syntax.as(FunctionParameterSyntax.self) else { return false }
                return parameter.attributes.isEmpty && !parameter.type.is(AttributedTypeSyntax.self)
            case .lookForImplicitClosureParameters: continue
            default: return false
            }
        }
        return false
    }
}

private extension TokenSyntax {
    func storedField(in path: URL, arguments: [String]) -> Int? {
        let offset = ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset)
        let request = Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
        guard let info = try? request.sendIfNotDisabled(),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.var.instance") == true,
              let source = info["key.filepath"] as? String, let field = info["key.offset"] as? Int64,
              source == path.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == path.resolvingSymlinksInPath()
        else { return nil }
        return Int(field)
    }
}
