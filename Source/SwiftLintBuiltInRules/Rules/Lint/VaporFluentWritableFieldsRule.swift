import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct VaporFluentWritableFieldsRule: AnalyzerRule {
    var configuration = VaporFluentWritableFieldsConfiguration()

    static let description = RuleDescription(
        identifier: "vapor_fluent_writable_fields",
        name: "Vapor Fluent Writable Fields",
        description: "Review request-decoded model fields outside the configured allowlist before a direct save",
        rationale: """
            Configure exact model, Vapor and Fluent USRs, the complete set of model properties still controlled by
            request data after decoding and afterDecode, and the allowed model properties. These sets are project
            contracts: update them for new fields, CodingKeys, custom decoding, wrappers and hooks. An incomplete
            contract can miss a newly writable field. The checked path is a direct request decode followed by an async
            save of the same immutable binding on the same request's configured database property. Only literal
            property assignments with explicitly configured side-effect-free field USRs are tracked between them.
            Other mappings, mutations, control flow and interprocedural paths remain unverified. A model type alone
            is never treated as persistence. The finding describes the input before save, not the persisted value.
            Save middleware, database triggers and other later effects are not inspected.
            """,
        kind: .lint,
        nonTriggeringExamples: [],
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    // The two evidence paths share SourceKit resolution and one project configuration.
    // swiftlint:disable:next function_body_length cyclomatic_complexity
    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !compilerArguments.isEmpty,
              !configuration.modelUSR.isEmpty, !configuration.requestContentUSR.isEmpty,
              !configuration.decodeUSR.isEmpty, !configuration.saveUSR.isEmpty,
              !configuration.requestDatabaseUSR.isEmpty else { return [] }
        func matches(_ position: AbsolutePosition, usr: String, module: String?) -> Bool {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            )
            guard let response = try? request.sendIfNotDisabled() else { return false }
            let info = SourceKittenDictionary(response)
            return ([info] + info.secondarySymbols).contains { symbol in
                guard (symbol.value["key.usr"] as? String) == usr else { return false }
                return module == nil || symbol.moduleName?.split(separator: ".").first == Substring(module!)
            }
        }
        let inventory = FluentFieldInventoryVisitor(viewMode: .sourceAccurate)
        inventory.walk(file.syntaxTree)
        var discoveredFields = Set<String>()
        if configuration.standardDecoderModelUSRs.contains(configuration.modelUSR) {
            let matching = inventory.models.filter { matches($0.name, usr: configuration.modelUSR, module: nil) }
            let conflicting = inventory.overrides.contains {
                matches($0, usr: configuration.modelUSR, module: nil)
            }
            if matching.count == 1, let model = matching.first, !model.hasOverride, !conflicting {
                for field in model.fields {
                    let expected = field.optional ? "s:9FluentKit6FieldsPAAE13OptionalFielda" :
                        "s:9FluentKit6FieldsPAAE5Fielda"
                    if matches(field.wrapper, usr: expected, module: "FluentKit") {
                        discoveredFields.insert(field.name)
                    }
                }
            }
        }
        let visitor = VaporFluentDirectFlowVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let directFindings: [StyleViolation] = visitor.candidates.compactMap { candidate in
            guard matches(candidate.model, usr: configuration.modelUSR, module: nil),
                  matches(candidate.content, usr: configuration.requestContentUSR, module: "Vapor"),
                  matches(candidate.decode, usr: configuration.decodeUSR, module: "Vapor"),
                  matches(candidate.save, usr: configuration.saveUSR, module: "FluentKit"),
                  matches(candidate.database, usr: configuration.requestDatabaseUSR, module: nil) else { return nil }
            for field in candidate.overrides {
                guard configuration.safeOverrideFieldUSRs.contains(where: { entry in
                    entry.hasPrefix(field.name + "=") &&
                        matches(field.position, usr: String(entry.dropFirst(field.name.count + 1)), module: nil)
                }) else { return nil }
            }
            let fields = configuration.decodedFieldsAfterHooks.union(discoveredFields)
                .subtracting(configuration.allowedFields)
                .subtracting(candidate.overrides.map(\.name))
            guard !fields.isEmpty else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.decode),
                                  reason: "Potentially request-controlled before save: " +
                                    fields.sorted().joined(separator: ", "))
        }
        let bulk = VaporFluentBulkDenylistVisitor(viewMode: .sourceAccurate)
        bulk.walk(file.syntaxTree)
        func symbol(_ position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            try? Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            ).sendIfNotDisabled()
        }
        // This closure verifies each link of the same constrained SourceKit evidence chain.
        // swiftlint:disable:next closure_body_length
        let bulkFindings: [StyleViolation] = bulk.candidates.compactMap { candidate in
            guard !configuration.bulkDatabaseKeys.isEmpty else { return nil }
            if let post = candidate.post {
                guard let response = symbol(post), let usr = response["key.usr"] as? String,
                      configuration.vaporPostUSRs.contains(usr),
                      response["key.modulename"] as? String == "Vapor",
                      response["key.name"] as? String == "post(_:use:)" else { return nil }
            }
            let positions = candidate.captures
            func same(_ first: String, _ second: String) -> Bool {
                guard let left = positions[first], let right = positions[second],
                      let usr = symbol(left)?["key.usr"] as? String else { return false }
                return symbol(right)?["key.usr"] as? String == usr
            }
            let bindings = [
                ("dataDecl", "dataRef"),
                ("writableDecl", "writableRef"),
                ("pairsDecl", "pairsRef"),
                ("valuesDecl", "valuesRef"),
                ("request", "requestRef"),
                ("mapArg1", "mapArg2"),
            ]
            for (declaration, reference) in bindings {
                guard same(declaration, reference) else { return nil }
            }
            guard let filterArg = positions["filterArg"], let mapArg = positions["mapArg1"],
                  let filterUSR = symbol(filterArg)?["key.usr"] as? String,
                  let mapUSR = symbol(mapArg)?["key.usr"] as? String, filterUSR != mapUSR,
                  symbol(filterArg)?["key.name"] as? String == "$0",
                  symbol(mapArg)?["key.name"] as? String == "$0" else { return nil }
            let required = [
                "content": (configuration.requestContentUSR, "Vapor"),
                "decode": (configuration.decodeUSR, "Vapor"),
                "database": (configuration.requestDatabaseUSR, ""),
                "model": (configuration.modelUSR, ""),
                "filter": ("s:SD6filterySDyxq_GSbx3key_q_5valuet_tqd__YKXEqd__YKs5ErrorRd__lF", "Swift"),
                "inequality": ("s:SQsRi_zRi0_zrlE2neoiySbx_xtFZ::SYNTHESIZED::s:SS", "Swift"),
                "map": ("s:SlsE3mapySayqd__Gqd__7ElementQzqd_0_YKXEqd_0_YKs5ErrorRd_0_r0_lF::" +
                    "SYNTHESIZED::s:SD", "Swift"),
                "fieldKey": ("s:9FluentKit8FieldKeyO6stringyACSScACmF", "FluentKit"),
                "bind": ("s:9FluentKit13DatabaseQueryV5ValueO4bindyAESE_s8SendablepcAEmF", "FluentKit"),
                "dictionary": ("s:SD20uniqueKeysWithValuesSDyxq_Gqd__n_tcSTRd__x_q_t7ElementRtd__lufc", "Swift"),
                "query": ("s:9FluentKit5ModelPAAE5query2onAA12QueryBuilderCyxGAA8Database_p_tFZ", "FluentKit"),
                "set": ("s:9FluentKit12QueryBuilderC3setyACyxGXDSDyAA8FieldKeyOAA08DatabaseC0V5ValueOGF", "FluentKit"),
                "update": ("s:9FluentKit12QueryBuilderC6updateyyYaKF", "FluentKit"),
            ]
            for (key, (usr, module)) in required {
                guard let position = positions[key],
                      matches(position, usr: usr, module: module.isEmpty ? nil : module) else { return nil }
            }
            let keys = configuration.bulkDatabaseKeys.subtracting(configuration.bulkAllowedKeys)
                .subtracting([candidate.excludedKey])
            guard !keys.isEmpty, let position = positions["set"] else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: "Potentially request-controlled database keys: " +
                                    keys.sorted().joined(separator: ", "))
        }
        return directFindings + bulkFindings
    }
}

final class VaporFluentDirectFlowVisitor: SyntaxVisitor {
    struct Override {
        let name: String
        let position: AbsolutePosition
    }
    struct Candidate {
        let model: AbsolutePosition
        let content: AbsolutePosition
        let decode: AbsolutePosition
        let save: AbsolutePosition
        let database: AbsolutePosition
        let overrides: [Override]
    }

    var candidates: [Candidate] = []

    override func visitPost(_ node: CodeBlockItemListSyntax) {
        guard !isConditional(node),
              !VaporFluentBulkDenylistVisitor.isInsideUnverifiedBranch(Syntax(node)) else { return }
        let statements = Array(node)
        guard statements.count >= 2 else { return }
        for index in 0..<(statements.count - 1) {
            if statements[..<index].contains(where: {
                $0.item.is(ReturnStmtSyntax.self) || $0.item.is(ThrowStmtSyntax.self)
            }) {
                continue
            }
            guard let declaration = statements[index].item.as(VariableDeclSyntax.self),
                  declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.attributes.isEmpty,
                  let binding = declaration.bindings.onlyElement,
                  let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                  let attempt = binding.initializer?.value.as(TryExprSyntax.self),
                  attempt.questionOrExclamationMark == nil,
                  let call = attempt.expression.as(FunctionCallExprSyntax.self),
                  let decode = call.calledExpression.as(MemberAccessExprSyntax.self),
                  decode.declName.baseName.text == "decode",
                  let content = decode.base?.as(MemberAccessExprSyntax.self),
                  content.declName.baseName.text == "content",
                  let request = content.base?.as(DeclReferenceExprSyntax.self),
                  let argument = call.arguments.onlyElement, argument.label == nil,
                  let metatype = argument.expression.as(MemberAccessExprSyntax.self),
                  metatype.declName.baseName.text == "self",
                  let model = metatype.base?.as(DeclReferenceExprSyntax.self) else { continue }
            var overrides: [Override] = []
            for later in statements[(index + 1)...] {
                if let assignment = safeLiteralAssignment(later, pattern: pattern) {
                    overrides.append(assignment)
                    continue
                }
                guard let saveAttempt = later.item.as(TryExprSyntax.self), saveAttempt.questionOrExclamationMark == nil,
                      let awaited = saveAttempt.expression.as(AwaitExprSyntax.self),
                      let saveCall = awaited.expression.as(FunctionCallExprSyntax.self),
                      let save = saveCall.calledExpression.as(MemberAccessExprSyntax.self),
                      save.declName.baseName.text == "save", let saveArgument = saveCall.arguments.onlyElement,
                      saveArgument.label?.text == "on",
                      let database = saveArgument.expression.as(MemberAccessExprSyntax.self),
                      database.declName.baseName.text == "db",
                      let databaseBase = database.base?.as(DeclReferenceExprSyntax.self),
                      sameDeclaration(request, databaseBase),
                      let receiver = save.base?.as(DeclReferenceExprSyntax.self), resolves(receiver, to: pattern)
                else { break }
                candidates.append(Candidate(model: model.positionAfterSkippingLeadingTrivia,
                                            content: content.declName.positionAfterSkippingLeadingTrivia,
                                            decode: decode.declName.positionAfterSkippingLeadingTrivia,
                                            save: save.declName.positionAfterSkippingLeadingTrivia,
                                            database: database.declName.positionAfterSkippingLeadingTrivia,
                                            overrides: overrides))
                break
            }
        }
    }

    private func safeLiteralAssignment(_ item: CodeBlockItemSyntax, pattern: IdentifierPatternSyntax) -> Override? {
        guard let sequence = item.item.as(SequenceExprSyntax.self), sequence.elements.count == 3 else { return nil }
        let elements = Array(sequence.elements)
        guard let field = elements[0].as(MemberAccessExprSyntax.self),
              let receiver = field.base?.as(DeclReferenceExprSyntax.self), resolves(receiver, to: pattern),
              elements[1].is(AssignmentExprSyntax.self), isLiteral(elements[2]) else { return nil }
        return Override(name: field.declName.baseName.text, position: field.declName.positionAfterSkippingLeadingTrivia)
    }

    private func isLiteral(_ expression: ExprSyntax) -> Bool {
        if let string = expression.as(StringLiteralExprSyntax.self) {
            return string.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
        }
        return expression.is(IntegerLiteralExprSyntax.self) || expression.is(FloatLiteralExprSyntax.self) ||
            expression.is(BooleanLiteralExprSyntax.self) || expression.is(NilLiteralExprSyntax.self)
    }

    private func isConditional(_ node: CodeBlockItemListSyntax) -> Bool {
        var cursor = node.parent
        while let current = cursor {
            if current.is(FunctionDeclSyntax.self) {
                return false
            }
            if current.is(IfExprSyntax.self) || current.is(SwitchCaseSyntax.self) || current.is(ForStmtSyntax.self) ||
                current.is(WhileStmtSyntax.self) || current.is(RepeatStmtSyntax.self) ||
                current.is(IfConfigClauseSyntax.self) {
                return true
            }
            cursor = current.parent
        }
        return false
    }

    private func declarationID(of reference: DeclReferenceExprSyntax) -> SyntaxIdentifier? {
        guard let identifier = Identifier(reference.baseName) else { return nil }
        for result in reference.lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first.map { Syntax($0.syntax).id }
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }

    func sameDeclaration(_ lhs: DeclReferenceExprSyntax, _ rhs: DeclReferenceExprSyntax) -> Bool {
        guard let declaration = declarationID(of: lhs) else { return false }
        return declarationID(of: rhs) == declaration
    }

    private func resolves(_ reference: DeclReferenceExprSyntax, to pattern: IdentifierPatternSyntax) -> Bool {
        declarationID(of: reference) == pattern.id
    }
}

/// Collects only locally declared field wrappers. The model-level decoder contract is external configuration.
final class FluentFieldInventoryVisitor: SyntaxVisitor {
    struct Field {
        let name: String
        let wrapper: AbsolutePosition
        let optional: Bool
    }
    struct Model {
        let name: AbsolutePosition
        let fields: [Field]
        let hasOverride: Bool
    }

    private(set) var models: [Model] = []
    private(set) var overrides: [AbsolutePosition] = []

    override func visitPost(_ node: ClassDeclSyntax) {
        var fields: [Field] = []
        var hasOverride = false
        for member in node.memberBlock.members {
            if Self.isDecoderOrHook(member.decl) || member.decl.is(IfConfigDeclSyntax.self) {
                hasOverride = true
            }
            guard let variable = member.decl.as(VariableDeclSyntax.self), !variable.hasError,
                  !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
                  let binding = variable.bindings.onlyElement,
                  binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
            for attribute in variable.attributes {
                guard let attribute = attribute.as(AttributeSyntax.self),
                      let wrapper = attribute.attributeName.as(IdentifierTypeSyntax.self)?.name,
                      ["Field", "OptionalField"].contains(wrapper.text) else { continue }
                fields.append(Field(name: name.text, wrapper: wrapper.positionAfterSkippingLeadingTrivia,
                                    optional: wrapper.text == "OptionalField"))
            }
        }
        models.append(Model(name: node.name.positionAfterSkippingLeadingTrivia, fields: fields,
                            hasOverride: hasOverride))
    }

    override func visitPost(_ node: ExtensionDeclSyntax) {
        guard node.memberBlock.members.contains(where: {
            Self.isDecoderOrHook($0.decl) || $0.decl.is(IfConfigDeclSyntax.self)
        }) else { return }
        let name = node.extendedType.as(IdentifierTypeSyntax.self)?.name ??
            node.extendedType.as(MemberTypeSyntax.self)?.name
        guard let name else { return }
        overrides.append(name.positionAfterSkippingLeadingTrivia)
    }

    private static func isDecoderOrHook(_ decl: DeclSyntax) -> Bool {
        if let function = decl.as(FunctionDeclSyntax.self), function.name.text == "afterDecode" {
            return true
        }
        guard let initializer = decl.as(InitializerDeclSyntax.self) else { return false }
        return initializer.signature.parameterClause.parameters.contains { $0.firstName.text == "from" }
    }
}
