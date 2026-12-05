import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct MemoizedFieldNameRule: AnalyzerRule {
    var configuration = MemoizedFieldNameConfiguration()

    static let description = RuleDescription(
        identifier: "memoized_field_name",
        name: "Memoized Field Name",
        description: "Name a configured private cache field after its sole memoizing method",
        rationale: """
            Configure fields by Type.field or Module.Type.field for a project's documented cache convention.
            A method named image() that returns its cached result, or computes and stores it on the first
            call, can name its private storage cachedImage. The analyzer checks every reference to the
            field, validates the proposed name in context, and leaves shared, lazy or multistage storage
            to the project. An empty fields list keeps the rule inactive.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "final class Store { private lazy var image = 42 }",
        ]),
        triggeringExamples: [
            """
            func load() -> Int { 42 }
            final class Store {
                private var ↓slot: Int?
                func image() -> Int {
                    if let hit = slot { return hit }
                    let result = load()
                    slot = result
                    return result
                }
            }
            """.asExample(configuration: ["fields": ["Store.slot"]]),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard configuration.fields.isNotEmpty, let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments),
              let index = try? Request.index(file: path.filepath, arguments: compilerArguments).sendIfNotDisabled()
        else { return [] }
        let entries = SourceKittenDictionary(index)
        return visitor.sites.compactMap { site in
            guard let symbol = site.field.symbol(in: path, arguments: compilerArguments),
                  let usr = symbol.symbolIdentifier, let module = symbol.moduleName,
                  configuration.fields.contains(site.path) || configuration.fields.contains(module + "." + site.path),
                  site.hasExclusiveReferences(to: usr, index: entries, file: file),
                  site.body.verifiesLocals(path: path, arguments: compilerArguments),
                  site.verifiesRename(in: file, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: site.field.positionAfterSkippingLeadingTrivia)
            let reason = "Name the private storage for \(site.method)() `\(site.expected)`"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension MemoizedFieldNameRule {
    final class Visitor: SyntaxVisitor {
        var sites = [Site]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }

    struct Site {
        let field: TokenSyntax
        let method: String
        let path: String
        let expected: String
        let body: MemoizingBody

        init?(_ function: FunctionDeclSyntax) {
            guard function.attributes.isEmpty, function.genericParameterClause == nil,
                  function.signature.effectSpecifiers == nil, function.genericWhereClause == nil,
                  function.signature.parameterClause.parameters.isEmpty,
                  let result = function.signature.returnClause?.type,
                  function.modifiers.allSatisfy({
                      ["internal", "private", "fileprivate", "mutating", "final"].contains($0.name.text)
                  }),
                  let body = MemoizingBody(function.body),
                  let block = function.parent?.parent?.parent?.as(MemberBlockSyntax.self),
                  let owner = Self.owner(of: block),
                  owner.parent?.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
                  let field = block.members.lazy.compactMap({ Self.storage($0, result: result) }).first(where: {
                      $0.text.utf8.elementsEqual(body.read.text.utf8) &&
                          $0.text.utf8.elementsEqual(body.write.text.utf8)
                  }) else { return nil }
            let method = function.name.text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            guard let first = method.first, first.isLowercase else { return nil }
            let expected = "cached" + first.uppercased() + method.dropFirst()
            guard !field.text.utf8.elementsEqual(expected.utf8) else { return nil }
            self.field = field
            self.method = method
            self.expected = expected
            self.body = body
            path = owner.text + "." + field.text
        }

        func hasExclusiveReferences(to usr: String, index: SourceKittenDictionary, file: SwiftLintFile) -> Bool {
            let references = index.traverseEntitiesDepthFirst { _, entity -> ByteCount? in
                guard entity.symbolIdentifier == usr, entity.kind == "source.lang.swift.ref.var.instance",
                      let line = entity.line, let column = entity.column else { return nil }
                return file.stringView.byteOffset(forLine: line, bytePosition: column)
            }
            let expected = [body.read, body.write].map { ByteCount($0.positionAfterSkippingLeadingTrivia) }
            return Set(references) == Set(expected)
        }

        func verifiesRename(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            let tokens = [field, body.read, body.write].sorted { $0.position < $1.position }
            var bytes = Array(file.contents.utf8)
            var adjusted = [Int: Int]()
            var shift = 0
            for token in tokens {
                let old = token.positionAfterSkippingLeadingTrivia.utf8Offset
                adjusted[old] = old + shift
                shift += expected.utf8.count - token.text.utf8.count
            }
            for token in tokens.reversed() {
                let start = token.positionAfterSkippingLeadingTrivia.utf8Offset
                let range = start..<token.endPositionBeforeTrailingTrivia.utf8Offset
                guard range.upperBound <= bytes.count else { return false }
                bytes.replaceSubrange(range, with: expected.utf8)
            }
            guard let source = String(bytes: bytes, encoding: .utf8),
                  let declaration = adjusted[field.positionAfterSkippingLeadingTrivia.utf8Offset] else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                let offsets = [body.read, body.write].compactMap {
                    adjusted[$0.positionAfterSkippingLeadingTrivia.utf8Offset]
                }
                return offsets.count == 2 && offsets.allSatisfy {
                    let request = Request.cursorInfoWithoutSymbolGraph(
                        file: virtual.filepath, offset: ByteCount($0), arguments: inputs
                    )
                    return (try? request.sendIfNotDisabled())?["key.offset"] as? Int64 == Int64(declaration)
                }
            }
        }

        private static func owner(of block: MemberBlockSyntax) -> TokenSyntax? {
            if let owner = block.parent?.as(StructDeclSyntax.self), owner.attributes.isEmpty {
                return owner.name
            }
            guard let owner = block.parent?.as(ClassDeclSyntax.self), owner.attributes.isEmpty,
                  owner.inheritanceClause == nil, owner.modifiers.contains(where: { $0.name.text == "final" })
            else { return nil }
            return owner.name
        }

        private static func storage(_ item: MemberBlockItemSyntax, result: TypeSyntax) -> TokenSyntax? {
            guard let variable = item.decl.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                  variable.bindingSpecifier.tokenKind == .keyword(.var), let modifier = variable.modifiers.onlyElement,
                  modifier.name.tokenKind == .keyword(.private), modifier.detail == nil,
                  let binding = variable.bindings.onlyElement, binding.accessorBlock == nil,
                  binding.initializer == nil || binding.initializer?.value.is(NilLiteralExprSyntax.self) == true,
                  let wrapped = binding.typeAnnotation?.type.as(OptionalTypeSyntax.self)?.wrappedType,
                  wrapped.trimmedDescription.utf8.elementsEqual(result.trimmedDescription.utf8) else { return nil }
            return binding.pattern.as(IdentifierPatternSyntax.self)?.identifier
        }
    }
}

private struct MemoizingBody {
    let read: TokenSyntax
    let write: TokenSyntax
    let hit: TokenSyntax
    let hitReturn: TokenSyntax
    let fresh: TokenSyntax
    let storedValue: TokenSyntax
    let freshReturn: TokenSyntax

    init?(_ body: CodeBlockSyntax?) {
        guard let list = body?.statements, list.count == 4 else { return nil }
        let items = Array(list)
        guard let condition = items[0].item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self),
              condition.elseBody == nil,
              let test = condition.conditions.onlyElement?.condition.as(OptionalBindingConditionSyntax.self),
              test.bindingSpecifier.tokenKind == .keyword(.let),
              let hit = test.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let read = test.initializer?.value.storageName,
              let hitReturn = condition.body.statements.onlyElement?.returnedName,
              let local = items[1].item.as(VariableDeclSyntax.self), local.bindingSpecifier.tokenKind == .keyword(.let),
              local.attributes.isEmpty, local.modifiers.isEmpty, let binding = local.bindings.onlyElement,
              let fresh = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil, call.calledExpression.storageName != nil,
              let assignment = items[2].item.as(InfixOperatorExprSyntax.self),
              assignment.operator.is(AssignmentExprSyntax.self),
              let write = assignment.leftOperand.storageName,
              let storedValue = assignment.rightOperand.as(DeclReferenceExprSyntax.self)?.baseName,
              let freshReturn = items[3].returnedName else { return nil }
        self.read = read
        self.write = write
        self.hit = hit
        self.hitReturn = hitReturn
        self.fresh = fresh
        self.storedValue = storedValue
        self.freshReturn = freshReturn
    }

    func verifiesLocals(path: URL, arguments: [String]) -> Bool {
        [(hitReturn, hit), (storedValue, fresh), (freshReturn, fresh)].allSatisfy { use, declaration in
            let observed = use.symbol(in: path, arguments: arguments)
            let offset = declaration.positionAfterSkippingLeadingTrivia.utf8Offset
            return observed?.value["key.offset"] as? Int64 == Int64(offset)
        }
    }
}

private extension CodeBlockItemSyntax {
    var returnedName: TokenSyntax? {
        item.as(ReturnStmtSyntax.self)?.expression?.as(DeclReferenceExprSyntax.self)?.baseName
    }
}

private extension ExprSyntax {
    var storageName: TokenSyntax? {
        if let reference = `as`(DeclReferenceExprSyntax.self) {
            return reference.baseName
        }
        guard let member = `as`(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { return nil }
        return member.declName.baseName
    }
}

private extension TokenSyntax {
    func symbol(in path: URL, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}
