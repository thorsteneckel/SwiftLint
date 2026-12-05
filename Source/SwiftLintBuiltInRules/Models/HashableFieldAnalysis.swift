import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Compiler-verified stored fields and equality/hash witnesses of one scalar struct.
enum HashableFieldAnalysis {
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
                context.symbol(parameter.secondName ?? parameter.firstName)?.symbolIdentifier
            }
            guard Set(params).count == 2, let entries = Self.storedFields(members, context),
                  let components = Self.compared(expression, params: Set(params), fields: entries, context: context)
            else { return nil }
            stored = entries
            equal = Dictionary(grouping: components, by: \.usr).mapValues { Set($0.map(\.form)) }
            hash = functions.first {
                $0.name.text == "hash" && context.isWitness($0.name, of: "s:SH4hash4intoys6HasherVz_tF")
            }
        }

        private static let scalarTypeUSRs: Set<String> = [
            "$sSbD",
            "$sSiD",
            "$sSuD",
            "$sSSD",
            "$sSsD",
            "$sSJD",
            "$sSfD",
            "$sSdD",
            "$ss4Int8VD",
            "$ss5UInt8VD",
            "$ss5Int16VD",
            "$ss6UInt16VD",
            "$ss5Int32VD",
            "$ss6UInt32VD",
            "$ss5Int64VD",
            "$ss6UInt64VD",
            "$ss6Int128VD",
            "$ss7UInt128VD",
        ]

        private static func storedFields(_ members: [DeclSyntax], _ context: Context) -> [String: TokenSyntax]? {
            var fields = [String: TokenSyntax]()
            for property in members.compactMap({ $0.as(VariableDeclSyntax.self) }) {
                if property.modifiers.contains(where: { $0.name.text == "static" }) {
                    continue
                }
                guard property.attributes.isEmpty, !property.modifiers.contains(where: { $0.name.text == "lazy" })
                else { return nil }
                for binding in property.bindings {
                    if binding.accessorBlock != nil {
                        continue
                    }
                    guard binding.initializer == nil,
                          let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                          let info = context.symbol(name), let usr = info.symbolIdentifier,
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
                  let left = lhs.owner.flatMap({ context.symbol($0)?.symbolIdentifier }),
                  let right = rhs.owner.flatMap({ context.symbol($0)?.symbolIdentifier }),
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
            guard let info = context.symbol(token), let usr = info.symbolIdentifier, fields[usr] != nil,
                  form == .raw || ["$sSSD", "$sSsD"].contains(info.value["key.typeusr"] as? String) else { return nil }
            return (owner, Component(token: token, usr: usr, form: form))
        }

        func manuallyHashed(context: Context) -> [Component]? {
            guard let hash else { return nil }
            guard let parameter = hash.signature.parameterClause.parameters.onlyElement,
                  let hasher = context.symbol(parameter.secondName ?? parameter.firstName)?.symbolIdentifier,
                  let items = hash.body?.statements else { return nil }
            var values = [Component]()
            for item in items {
                guard let call = item.item.as(FunctionCallExprSyntax.self),
                      let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                      let base = member.base?.as(DeclReferenceExprSyntax.self),
                      context.symbol(base.baseName)?.symbolIdentifier == hasher,
                      member.declName.baseName.text == "combine",
                      context.standard(member.declName.baseName, "combine(_:)"),
                      let arg = call.arguments.onlyElement, arg.label == nil,
                      let field = Self.projection(arg.expression, fields: stored, context: context),
                      field.owner == nil || field.owner?.tokenKind == .keyword(.self) else { return nil }
                values.append(field.value)
            }
            return values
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
