import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ValueDataClassRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "value_data_class",
        name: "Value Data Class",
        description: "Review whether this private immutable data class should use value semantics",
        rationale: """
            A private final class that only assigns standard scalar values to stored let properties may be a
            struct when its instances are only read. The analyzer follows direct construction and local immutable
            bindings and checks the proposed declaration with the compiler. Shared identity, escaping instances,
            inheritance, extensions, Objective-C or persistence annotations, and published interfaces require
            their own contracts. Review the intended copying and sharing semantics before changing the type.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            private final class Key { let id: Int; init(_ id: Int) { self.id = id } }
            func identifier() -> ObjectIdentifier { ObjectIdentifier(Key(1)) }
            """,
        ]),
        triggeringExamples: #examples([
            """
            private final class ↓Key { let id: Int; init(_ id: Int) { self.id = id } }
            func number() -> Int { Key(1).id }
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
        guard visitor.candidates.isNotEmpty, !visitor.hasMacros,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let context = Context(file: file, path: path, arguments: compilerArguments, conditional: visitor.conditional)
        return visitor.candidates.compactMap { candidate in
            guard candidate.hasOnlyFieldReads(context), candidate.canBeStruct(context) else { return nil }
            let location = Location(file: file, position: candidate.type.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()
        var conditional = Set<String>()
        var hasMacros = false

        override func visitPost(_ node: ClassDeclSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }

        override func visitPost(_ node: IfConfigDeclSyntax) {
            conditional.formUnion(node.tokens(viewMode: .sourceAccurate).compactMap { Identifier($0)?.name })
        }

        override func visitPost(_: MacroExpansionExprSyntax) { hasMacros = true }

        override func visitPost(_: MacroExpansionDeclSyntax) { hasMacros = true }
    }
}

private extension ValueDataClassRule {
    struct Field {
        let name: TokenSyntax
        let type: TokenSyntax

        init?(_ node: MemberBlockItemSyntax) {
            guard let variable = node.decl.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                  variable.modifiers.allSatisfy({ ["private", "fileprivate", "internal"].contains($0.name.text) }),
                  variable.bindingSpecifier.tokenKind == .keyword(.let), let binding = variable.bindings.onlyElement,
                  binding.initializer == nil, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let type = binding.typeAnnotation?.type,
                  let token = type.as(IdentifierTypeSyntax.self)?.name ?? type.as(MemberTypeSyntax.self)?.name
            else { return nil }
            self.name = name
            self.type = token
        }
    }

    struct Candidate {
        let type: ClassDeclSyntax
        let final: TokenSyntax
        let fields: [Field]

        init?(_ type: ClassDeclSyntax) {
            guard type.parent?.parent?.parent?.is(SourceFileSyntax.self) == true, type.attributes.isEmpty,
                  type.inheritanceClause == nil, type.genericParameterClause == nil,
                  Set(type.modifiers.map(\.name.text)) == ["private", "final"],
                  let final = type.modifiers.first(where: { $0.name.text == "final" })?.name else { return nil }
            let fields = type.memberBlock.members.compactMap(Field.init)
            let initializers = type.memberBlock.members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
            guard fields.isNotEmpty, fields.count + 1 == type.memberBlock.members.count,
                  let constructor = initializers.onlyElement, Self.assigns(fields, in: constructor) else { return nil }
            self.type = type
            self.final = final
            self.fields = fields
        }

        private static func assigns(_ fields: [Field], in constructor: InitializerDeclSyntax) -> Bool {
            let parameters = constructor.signature.parameterClause.parameters
            guard constructor.attributes.isEmpty, constructor.optionalMark == nil,
                  constructor.genericParameterClause == nil,
                  constructor.signature.effectSpecifiers == nil, let body = constructor.body,
                  body.statements.count == fields.count, parameters.count == fields.count,
                  parameters.allSatisfy({ $0.attributes.isEmpty && $0.modifiers.isEmpty && $0.defaultValue == nil })
            else { return false }
            let targets = Set(fields.map(\.name.text))
            let inputs = Set(parameters.map { ($0.secondName ?? $0.firstName).text })
            var assigned = Set<String>()
            var consumed = Set<String>()
            for statement in body.statements {
                let tokens = statement.item.tokens(viewMode: .sourceAccurate).map(\.text)
                guard tokens.count == 5, tokens[0] == "self", tokens[1] == ".", tokens[3] == "=",
                      targets.contains(tokens[2]), inputs.contains(tokens[4]) else { return false }
                assigned.insert(tokens[2])
                consumed.insert(tokens[4])
            }
            return assigned == targets && consumed == inputs
        }

        func hasOnlyFieldReads(_ context: Context) -> Bool {
            guard let classID = context.symbol(type.name)?.symbolIdentifier,
                  let name = Identifier(type.name)?.name, !context.conditional.contains(name) else { return false }
            var properties = Set<String>()
            for field in fields {
                guard context.isScalar(field.type),
                      let usr = context.symbol(field.name)?.symbolIdentifier else { return false }
                properties.insert(usr)
            }
            var instantiated = false
            for token in context.tokens[name] ?? [] where token.id != type.name.id {
                guard let symbol = context.symbol(token) else { return false }
                guard symbol.symbolIdentifier == classID else { continue }
                guard let ref = token.parent?.as(DeclReferenceExprSyntax.self),
                      let call = ref.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == ref.id,
                      terminalField(of: call, properties: properties, context: context) ||
                      localReads(of: call, properties: properties, context: context) else { return false }
                instantiated = true
            }
            return instantiated
        }

        private func terminalField(
            of expression: some ExprSyntaxProtocol, properties: Set<String>, context: Context
        ) -> Bool {
            guard let member = expression.parent?.as(MemberAccessExprSyntax.self), member.base?.id == expression.id,
                  let usr = context.symbol(member.declName.baseName)?.symbolIdentifier else { return false }
            return properties.contains(usr)
        }

        private func localReads(of call: FunctionCallExprSyntax, properties: Set<String>, context: Context) -> Bool {
            guard let clause = call.parent?.as(InitializerClauseSyntax.self),
                  let binding = clause.parent?.as(PatternBindingSyntax.self),
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let spelling = Identifier(name)?.name,
                  let item = binding.parent?.parent?.as(VariableDeclSyntax.self), item.attributes.isEmpty,
                  item.bindingSpecifier.tokenKind == .keyword(.let), item.modifiers.isEmpty,
                  item.parent?.parent?.parent?.is(CodeBlockSyntax.self) == true,
                  !context.conditional.contains(spelling),
                  let usr = context.symbol(name)?.symbolIdentifier else { return false }
            var read = false
            for token in context.tokens[spelling] ?? [] where token.id != name.id {
                guard let ref = token.parent?.as(DeclReferenceExprSyntax.self) else { continue }
                guard let symbol = context.symbol(token) else { return false }
                guard symbol.symbolIdentifier == usr else { continue }
                guard terminalField(of: ref, properties: properties, context: context) else { return false }
                read = true
            }
            return read
        }

        func canBeStruct(_ context: Context) -> Bool {
            func range(of token: TokenSyntax) -> Range<Int> {
                token.positionAfterSkippingLeadingTrivia.utf8Offset..<token.endPositionBeforeTrailingTrivia.utf8Offset
            }
            var bytes = Array(context.file.contents.utf8)
            bytes.replaceSubrange(range(of: type.classKeyword), with: "struct".utf8)
            bytes.removeSubrange(range(of: final))
            guard let proposed = String(bytes: bytes, encoding: .utf8) else { return false }
            let arguments = context.arguments
            return context.path.withTypeCheckedBuffer(contents: proposed, compilerArguments: arguments) { _, _ in true }
        }
    }

    final class Context {
        let file: SwiftLintFile
        let path: URL
        let arguments: [String]
        let conditional: Set<String>
        let tokens: [String: [TokenSyntax]]
        private var resolved = [Int: SourceKittenDictionary]()

        init(file: SwiftLintFile, path: URL, arguments: [String], conditional: Set<String>) {
            self.file = file
            self.path = path
            self.arguments = arguments
            self.conditional = conditional
            var tokens = [String: [TokenSyntax]]()
            for token in file.syntaxTree.tokens(viewMode: .sourceAccurate) {
                if let name = Identifier(token)?.name {
                    tokens[name, default: []].append(token)
                }
            }
            self.tokens = tokens
        }

        func symbol(_ token: TokenSyntax) -> SourceKittenDictionary? {
            let position = token.positionAfterSkippingLeadingTrivia.utf8Offset
            if let result = resolved[position] {
                return result
            }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: arguments
            )
            guard let data = try? request.sendIfNotDisabled(), data["key.usr"] != nil else { return nil }
            let symbol = SourceKittenDictionary(data)
            resolved[position] = symbol
            return symbol
        }

        func isScalar(_ token: TokenSyntax) -> Bool {
            let names = [
                "String",
                "Character",
                "Bool",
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
            guard let symbol = symbol(token), let name = symbol.name, names.contains(name) else { return false }
            return symbol.moduleName == "Swift" && symbol.value["key.is_system"]?.isEqualTo(true) == true
        }
    }
}
