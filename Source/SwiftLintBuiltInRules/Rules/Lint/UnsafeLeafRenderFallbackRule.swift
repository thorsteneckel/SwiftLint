import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct UnsafeLeafRenderFallbackRule: AnalyzerRule {
    var configuration = UnsafeLeafRenderFallbackConfiguration()

    static let description = RuleDescription(
        identifier: "unsafe_leaf_render_fallback",
        name: "Unsafe Leaf Render Fallback",
        description: "Review an unescaped Leaf render fallback after an encoded branch",
        rationale: """
            Configure exact LeafKit declaration USRs, HTML-registered tag USRs, and trusted HTML-text encoder USRs.
            The rule checks a narrow direct path: a guarded context string, a conditional returning the configured
            encoder's output, and a fallback returning the same unmodified string. The encoder and HTML context are
            explicit project contracts, not inferred from a name. Unresolved APIs, indirect flows, other branches,
            fragments, indirect helpers, and other insertion contexts are unverified. Findings are advisory and not
            a proof of
            safety. A mutable Boolean can take either value even if its default is true. The rule does not prove
            that the configured tag is registered or that the fallback occurs in a deployed application.
            Coordination with unsafe_leaf_tag_default and unsafe_leaf_fragment remains open.
            Enabling overlapping rules may produce duplicate findings until shared deduplication is implemented.
            """,
        kind: .lint,
        nonTriggeringExamples: [],
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !compilerArguments.isEmpty,
              !configuration.htmlTagUSRs.isEmpty, !configuration.htmlTextEncoderUSRs.isEmpty,
              !configuration.unsafeTagProtocolUSR.isEmpty, !configuration.contextParametersUSR.isEmpty,
              !configuration.leafDataStringPropertyUSR.isEmpty, !configuration.leafDataStringFactoryUSR.isEmpty
        else { return [] }
        func symbol(_ position: AbsolutePosition) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }
        func matches(_ position: AbsolutePosition, expected: Set<String>, module: String?) -> Bool {
            guard let primary = symbol(position) else { return false }
            return ([primary] + primary.secondarySymbols).contains { info in
                guard let usr = info.value["key.usr"] as? String, expected.contains(usr) else { return false }
                return module == nil || info.moduleName?.split(separator: ".").first == Substring(module!)
            }
        }
        let visitor = LeafRenderFallbackVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            guard matches(candidate.tag, expected: configuration.htmlTagUSRs, module: nil),
                  matches(candidate.protocolName, expected: [configuration.unsafeTagProtocolUSR], module: "LeafKit"),
                  matches(candidate.parameters, expected: [configuration.contextParametersUSR], module: "LeafKit"),
                  matches(candidate.property, expected: [configuration.leafDataStringPropertyUSR], module: "LeafKit"),
                  matches(candidate.encodedFactory, expected: [configuration.leafDataStringFactoryUSR],
                          module: "LeafKit"),
                  matches(candidate.rawFactory, expected: [configuration.leafDataStringFactoryUSR], module: "LeafKit"),
                  matches(candidate.encoder, expected: configuration.htmlTextEncoderUSRs, module: nil)
            else { return nil }
            if let helper = candidate.helper {
                guard let declared = symbol(helper.declaration)?.value["key.usr"] as? String,
                      let called = symbol(helper.call)?.value["key.usr"] as? String,
                      declared == called else { return nil }
            }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.rawFactory))
        }
    }
}

final class LeafRenderFallbackVisitor: SyntaxVisitor {
    struct Candidate {
        let tag: AbsolutePosition
        let protocolName: AbsolutePosition
        let parameters: AbsolutePosition
        let property: AbsolutePosition
        let encodedFactory: AbsolutePosition
        let rawFactory: AbsolutePosition
        let encoder: AbsolutePosition
        let helper: (declaration: AbsolutePosition, call: AbsolutePosition)?
    }

    var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionDeclSyntax) {
        guard node.name.text == "render", !node.modifiers.contains(where: {
                  $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
              }), let parameter = node.signature.parameterClause.parameters.onlyElement,
              parameter.firstName.text == "_", parameter.type.trimmedDescription == "LeafContext",
              node.signature.effectSpecifiers?.asyncSpecifier == nil,
              node.signature.returnClause?.type.trimmedDescription == "LeafData",
              let body = node.body,
              let parent = enclosingType(node),
              let protocolType = parent.inheritanceClause?.inheritedTypes.first(where: {
                  $0.type.trimmedDescription == "UnsafeUnescapedLeafTag"
              })?.type.as(IdentifierTypeSyntax.self) else { return }
        let contextName = (parameter.secondName ?? parameter.firstName).text
        let statements = Array(body.statements).filter { !isUnreachableFalseBranch($0) }
        guard (3...4).contains(statements.count), let guardStmt = statements[0].item.as(GuardStmtSyntax.self),
              let binding = guardStmt.conditions.onlyElement?.condition.as(OptionalBindingConditionSyntax.self),
              binding.bindingSpecifier.tokenKind == .keyword(.let),
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let initializer = binding.initializer?.value,
              initializer.tokens(viewMode: .sourceAccurate).map(\.text) ==
                [contextName, ".", "parameters", ".", "first", "?", ".", "string"],
              let parameters = initializer.tokens(viewMode: .sourceAccurate).first(where: { $0.text == "parameters" }),
              let property = initializer.tokens(viewMode: .sourceAccurate).first(where: { $0.text == "string" }),
              let expression = statements[statements.count - 2].item.as(ExpressionStmtSyntax.self),
              let branch = expression.expression.as(IfExprSyntax.self), branch.elseBody == nil,
              let condition = branch.conditions.onlyElement?.condition.as(DeclReferenceExprSyntax.self),
              hasDynamicBooleanProperty(named: condition.baseName.text, in: parent.members),
              let encodedReturn = branch.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self),
              let encoded = encodedReturn.expression?.as(FunctionCallExprSyntax.self),
              let encodedFactory = encoded.calledExpression.as(MemberAccessExprSyntax.self),
              encodedFactory.base == nil, encodedFactory.declName.baseName.text == "string",
              let encoderCall = encoded.arguments.onlyElement?.expression.as(FunctionCallExprSyntax.self),
              let encoder = encoderCall.calledExpression.as(DeclReferenceExprSyntax.self),
              let encodedArgument = encoderCall.arguments.onlyElement?.expression.as(DeclReferenceExprSyntax.self),
              encodedArgument.baseName.text == name,
              let rawReturn = statements.last?.item.as(ReturnStmtSyntax.self),
              let raw = rawReturn.expression?.as(FunctionCallExprSyntax.self),
              let rawArgument = raw.arguments.onlyElement?.expression.as(DeclReferenceExprSyntax.self),
              rawArgument.baseName.text == name else { return }
        guard let rawResult = rawOutput(raw, statements: statements) else { return }
        candidates.append(Candidate(tag: parent.name.positionAfterSkippingLeadingTrivia,
                                    protocolName: protocolType.name.positionAfterSkippingLeadingTrivia,
                                    parameters: parameters.positionAfterSkippingLeadingTrivia,
                                    property: property.positionAfterSkippingLeadingTrivia,
                                    encodedFactory: encodedFactory.declName.positionAfterSkippingLeadingTrivia,
                                    rawFactory: rawResult.factory.positionAfterSkippingLeadingTrivia,
                                    encoder: encoder.positionAfterSkippingLeadingTrivia,
                                    helper: rawResult.helper))
    }

    private func rawOutput(
        _ raw: FunctionCallExprSyntax, statements: [CodeBlockItemSyntax]
    ) -> (factory: TokenSyntax, helper: (declaration: AbsolutePosition, call: AbsolutePosition)?)? {
        if statements.count == 3,
           let factory = raw.calledExpression.as(MemberAccessExprSyntax.self), factory.base == nil,
           factory.declName.baseName.text == "string" {
            return (factory.declName.baseName, nil)
        }
        if statements.count == 4,
                  let declaration = statements[1].item.as(FunctionDeclSyntax.self),
                  let call = raw.calledExpression.as(DeclReferenceExprSyntax.self),
                  call.baseName.text == declaration.name.text,
                  let factory = simpleRawHelper(declaration) {
            return (factory, (declaration.name.positionAfterSkippingLeadingTrivia,
                              call.baseName.positionAfterSkippingLeadingTrivia))
        }
        return nil
    }

    private func isUnreachableFalseBranch(_ statement: CodeBlockItemSyntax) -> Bool {
        guard let expression = statement.item.as(ExpressionStmtSyntax.self),
              let branch = expression.expression.as(IfExprSyntax.self), branch.elseBody == nil,
              let condition = branch.conditions.onlyElement?.condition.as(BooleanLiteralExprSyntax.self) else {
            return false
        }
        return condition.literal.tokenKind == .keyword(.false)
    }

    private func simpleRawHelper(_ function: FunctionDeclSyntax) -> TokenSyntax? {
        guard function.modifiers.isEmpty, function.attributes.isEmpty,
              function.signature.effectSpecifiers == nil,
              function.signature.returnClause?.type.trimmedDescription == "LeafData",
              let parameter = function.signature.parameterClause.parameters.onlyElement,
              parameter.type.trimmedDescription == "String", parameter.defaultValue == nil,
              let body = function.body, body.statements.count == 1,
              let statement = body.statements.first?.item.as(ReturnStmtSyntax.self),
              let call = statement.expression?.as(FunctionCallExprSyntax.self),
              let factory = call.calledExpression.as(MemberAccessExprSyntax.self), factory.base == nil,
              factory.declName.baseName.text == "string",
              let argument = call.arguments.onlyElement?.expression.as(DeclReferenceExprSyntax.self),
              argument.baseName.text == (parameter.secondName ?? parameter.firstName).text else { return nil }
        return factory.declName.baseName
    }

    private func hasDynamicBooleanProperty(named name: String, in members: MemberBlockItemListSyntax) -> Bool {
        members.contains { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  let binding = variable.bindings.onlyElement,
                  binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name,
                  binding.accessorBlock == nil, binding.typeAnnotation?.type.trimmedDescription == "Bool"
            else { return false }
            return variable.bindingSpecifier.tokenKind == .keyword(.var)
        }
    }

    private func enclosingType(_ node: FunctionDeclSyntax)
        -> (name: TokenSyntax, inheritanceClause: InheritanceClauseSyntax?, members: MemberBlockItemListSyntax)? {
        var cursor = node.parent
        while let current = cursor {
            if let value = current.as(StructDeclSyntax.self) {
                return (value.name, value.inheritanceClause, value.memberBlock.members)
            }
            if let value = current.as(ClassDeclSyntax.self) {
                return (value.name, value.inheritanceClause, value.memberBlock.members)
            }
            if current.is(FunctionDeclSyntax.self) {
                return nil
            }
            cursor = current.parent
        }
        return nil
    }
}
