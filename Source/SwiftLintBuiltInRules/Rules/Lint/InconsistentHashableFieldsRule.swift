import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct InconsistentHashableFieldsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "inconsistent_hashable_fields",
        name: "Inconsistent Hashable Fields",
        description: "Equal values must feed equal components into their hasher",
        rationale: """
            A dictionary or set can miss an equal value when equality ignores an independent stored field
            but hashing includes it. Likewise, case-normalized strings must not be hashed as their original
            spelling. Check simple scalar structs with direct equality comparisons and either standard
            combine calls or compiler-synthesized hashing. A custom initializer or helper may enforce
            stronger invariants and requires separate review.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "struct Key: Hashable { let id: Int; let label: String }",
            """
            struct Key: Hashable {
                let id: Int, note: String
                static func == (a: Key, b: Key) -> Bool { a.id == b.id }
                func hash(into h: inout Hasher) { h.combine(id) }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            struct Key: Hashable {
                let id: Int, ↓note: String
                static func == (a: Key, b: Key) -> Bool { a.id == b.id }
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let context = Context(path: path, args: compilerArguments)
        return visitor.candidates.flatMap { type -> [StyleViolation] in
            guard let audit = Fields(type, context: context),
                  let components = audit.hashed(in: file.contents, context: context) else { return [] }
            var reported = Set<String>()
            return components.compactMap { component in
                let equal = audit.equal[component.usr, default: []]
                guard equal.isEmpty || (component.form == .raw && !equal.contains(.raw)),
                      reported.insert(component.usr).inserted else { return nil }
                let location = Location(file: file, position: component.token.positionAfterSkippingLeadingTrivia)
                let field = component.token.text
                let reason = equal.isEmpty
                    ? "Hashing includes `\(field)` even though equality ignores this independent stored field"
                    : "Hashing uses the raw spelling of `\(field)` while equality compares its normalized spelling"
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location, reason: reason)
            }
        }
    }
}

private extension InconsistentHashableFieldsRule {
    struct Context {
        let path: URL
        let args: [String]

        func symbol(_ token: TokenSyntax) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }

        func isWitness(_ token: TokenSyntax, of usr: String) -> Bool {
            let overrides = symbol(token)?.value["key.overrides"] as? [[String: any SourceKitRepresentable]]
            return overrides?.contains { $0["key.usr"] as? String == usr } == true
        }

        func standard(_ token: TokenSyntax, _ name: String) -> Bool {
            token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: args)
        }
    }

    enum Form: String {
        case raw, lowercased, uppercased
    }

    struct Component {
        let token: TokenSyntax
        let usr: String
        let form: Form
    }

    struct Fields {
        let type: StructDeclSyntax
        let stored: [String: TokenSyntax]
        let equal: [String: Set<Form>]
        let hash: FunctionDeclSyntax?

        init?(_ type: StructDeclSyntax, context: Context) {
            let members = type.memberBlock.members.map(\.decl)
            guard !members.contains(where: { $0.is(InitializerDeclSyntax.self) || $0.is(IfConfigDeclSyntax.self) })
            else { return nil }
            let functions = members.compactMap { $0.as(FunctionDeclSyntax.self) }
            guard let equals = functions.filter({
                $0.name.text == "==" && context.isWitness($0.name, of: "s:SQ2eeoiySbx_xtFZ")
            }).onlyElement, let item = equals.body?.statements.onlyElement?.item,
                  let expression = item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression
            else { return nil }
            let params = equals.signature.parameterClause.parameters.compactMap { parameter in
                context.symbol(parameter.secondName ?? parameter.firstName)?.usr
            }
            guard Set(params).count == 2, let entries = Self.storedFields(members, context),
                  let components = Self.compared(expression, params: Set(params), fields: entries, context: context)
            else { return nil }
            self.type = type
            stored = entries
            equal = Dictionary(grouping: components, by: \.usr).mapValues { Set($0.map(\.form)) }
            hash = functions.first {
                $0.name.text == "hash" && context.isWitness($0.name, of: "s:SH4hash4intoys6HasherVz_tF")
            }
        }

        private static let scalarTypeUSRs: Set<String> = [
            "$sSbD", "$sSiD", "$sSuD", "$sSSD", "$sSsD", "$sSJD", "$sSfD", "$sSdD",
            "$ss4Int8VD", "$ss5UInt8VD", "$ss5Int16VD", "$ss6UInt16VD", "$ss5Int32VD", "$ss6UInt32VD",
            "$ss5Int64VD", "$ss6UInt64VD", "$ss6Int128VD", "$ss7UInt128VD",
        ]

        private static func storedFields(_ members: [DeclSyntax], _ context: Context) -> [String: TokenSyntax]? {
            var fields = [String: TokenSyntax]()
            for property in members.compactMap({ $0.as(VariableDeclSyntax.self) }) {
                if property.modifiers.contains(where: { $0.name.text == "static" }) { continue }
                guard property.attributes.isEmpty, !property.modifiers.contains(where: { $0.name.text == "lazy" })
                else { return nil }
                for binding in property.bindings {
                    if binding.accessorBlock != nil { continue }
                    guard binding.initializer == nil,
                          let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                          let info = context.symbol(name), let usr = info.usr,
                          let type = info.value["key.typeusr"] as? String,
                          Self.scalarTypeUSRs.contains(type) else { return nil }
                    fields[usr] = name
                }
            }
            return fields
        }

        private static func compared(
            _ expression: ExprSyntax, params: Set<String>, fields: [String: TokenSyntax], context: Context
        ) -> [Component]? {
            guard let infix = expression.as(InfixOperatorExprSyntax.self),
                  let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  context.standard(operation, operation.text + "(_:_:)") else { return nil }
            if operation.text == "&&" {
                guard let lhs = compared(infix.leftOperand, params: params, fields: fields, context: context),
                      let rhs = compared(infix.rightOperand, params: params, fields: fields, context: context)
                else { return nil }
                return lhs + rhs
            }
            guard operation.text == "==",
                  let lhs = projection(infix.leftOperand, fields: fields, context: context),
                  let rhs = projection(infix.rightOperand, fields: fields, context: context),
                  lhs.value.usr == rhs.value.usr, lhs.value.form == rhs.value.form,
                  let left = lhs.owner.flatMap({ context.symbol($0)?.usr }),
                  let right = rhs.owner.flatMap({ context.symbol($0)?.usr }),
                  Set([left, right]) == params else { return nil }
            return [lhs.value]
        }

        private static func projection(
            _ expr: ExprSyntax, fields: [String: TokenSyntax], context: Context
        ) -> (owner: TokenSyntax?, value: Component)? {
            let expression: ExprSyntax
            let form: Form
            if let call = expr.as(FunctionCallExprSyntax.self) {
                guard call.arguments.isEmpty, call.trailingClosure == nil,
                      let method = call.calledExpression.as(MemberAccessExprSyntax.self), let base = method.base,
                      let transform = Form(rawValue: method.declName.baseName.text), transform != .raw,
                      context.standard(method.declName.baseName, transform.rawValue + "()") else { return nil }
                expression = base
                form = transform
            } else {
                expression = expr
                form = .raw
            }
            let owner: TokenSyntax?
            let token: TokenSyntax
            if let member = expression.as(MemberAccessExprSyntax.self),
               let base = member.base?.as(DeclReferenceExprSyntax.self) {
                token = member.declName.baseName
                owner = base.baseName
            } else if let bare = expression.as(DeclReferenceExprSyntax.self) {
                token = bare.baseName
                owner = nil
            } else {
                return nil
            }
            guard let info = context.symbol(token), let usr = info.usr, fields[usr] != nil,
                  form == .raw || ["$sSSD", "$sSsD"].contains(info.value["key.typeusr"] as? String) else { return nil }
            return (owner, Component(token: token, usr: usr, form: form))
        }

        func hashed(in source: String, context: Context) -> [Component]? {
            guard let hash else {
                guard isSynthesized(in: source, context: context) else { return nil }
                return stored.map { Component(token: $0.value, usr: $0.key, form: .raw) }
                    .sorted { $0.token.position < $1.token.position }
            }
            guard let parameter = hash.signature.parameterClause.parameters.onlyElement,
                  let hasher = context.symbol(parameter.secondName ?? parameter.firstName)?.usr,
                  let items = hash.body?.statements else { return nil }
            var values = [Component]()
            for item in items {
                guard let call = item.item.as(FunctionCallExprSyntax.self),
                      let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                      let base = member.base?.as(DeclReferenceExprSyntax.self),
                      context.symbol(base.baseName)?.usr == hasher,
                      member.declName.baseName.text == "combine",
                      context.standard(member.declName.baseName, "combine(_:)"),
                      let arg = call.arguments.onlyElement, arg.label == nil,
                      let field = Self.projection(arg.expression, fields: stored, context: context),
                      field.owner == nil || field.owner?.tokenKind == .keyword(.self) else { return nil }
                values.append(field.value)
            }
            return values
        }

        private func isSynthesized(in source: String, context: Context) -> Bool {
            let offset = type.memberBlock.rightBrace.positionAfterSkippingLeadingTrivia.utf8Offset
            var bytes = Array(source.utf8)
            guard offset <= bytes.count else { return false }
            let id = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let prefix = "\nprivate func _swiftLint\(id)(_ h: inout Swift.Hasher) { self."
            let middle = "hash(into: &h); _ = self."
            bytes.insert(contentsOf: (prefix + middle + "hashValue }\n").utf8, at: offset)
            guard let revised = String(bytes: bytes, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(
                revised, replacing: context.path, compilerArguments: context.args
            ) { url, args in
                let overlay = Context(path: url, args: args)
                let start = offset + prefix.utf8.count
                return [(start, "s:SH4hash4intoys6HasherVz_tF"), (start + middle.utf8.count, "s:SH9hashValueSivp")]
                    .allSatisfy { position, usr in
                        let token = TokenSyntax.identifier("", leadingTrivia: .spaces(position))
                        return overlay.symbol(token)?.value["key.is_synthesized"]?.isEqualTo(true) == true &&
                            overlay.isWitness(token, of: usr)
                    }
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [StructDeclSyntax]()

        override func visitPost(_ node: StructDeclSyntax) {
            if node.attributes.isEmpty, node.memberBlock.members.contains(where: {
                $0.decl.as(FunctionDeclSyntax.self)?.name.text == "=="
            }) {
                candidates.append(node)
            }
        }
    }
}
