import SwiftLintCore
import SwiftSyntax

/// A deliberately narrow registration shape. Symbol identity is checked by the analyzer.
final class LeafDefaultRegistrationVisitor: SyntaxVisitor {
    struct Tag {
        let name: String
        let declaration: AbsolutePosition
        let marker: AbsolutePosition
        let initializer: AbsolutePosition
        let label: String
        let initParameter: AbsolutePosition
        let initReference: AbsolutePosition
        let assignmentField: AbsolutePosition
        let context: AbsolutePosition
        let parameter: AbsolutePosition
        let reference: AbsolutePosition
        let field: AbsolutePosition
        let condition: AbsolutePosition
        let output: AbsolutePosition
        let safeOutput: AbsolutePosition
        let parameters: AbsolutePosition
        let value: AbsolutePosition
    }

    struct Registration {
        let name: String
        let function: AbsolutePosition
        let renderer: AbsolutePosition
        let constructor: AbsolutePosition
        let label: String?
    }

    private(set) var tags: [Tag] = []
    private(set) var registrations: [Registration] = []

    // Keep the linked initializer and render-path shape in one conservative match.
    // swiftlint:disable:next function_body_length
    override func visitPost(_ node: StructDeclSyntax) {
        guard let marker = node.inheritanceClause?.inheritedTypes.onlyElement?.type.as(IdentifierTypeSyntax.self),
              marker.name.text == "UnsafeUnescapedLeafTag", node.memberBlock.members.count == 3 else { return }
        let members = Array(node.memberBlock.members)
        guard let property = members[0].decl.as(VariableDeclSyntax.self),
              property.bindingSpecifier.tokenKind == .keyword(.let), property.attributes.isEmpty,
              let binding = property.bindings.onlyElement, binding.initializer == nil, binding.accessorBlock == nil,
              binding.typeAnnotation?.type.trimmedDescription == "Bool",
              let field = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let initializer = members[1].decl.as(InitializerDeclSyntax.self),
              let initParameter = initializer.signature.parameterClause.parameters.onlyElement,
              initParameter.type.trimmedDescription == "Bool",
              let defaultValue = initParameter.defaultValue?.value.as(BooleanLiteralExprSyntax.self),
              defaultValue.literal.tokenKind == .keyword(.false),
              let initBody = initializer.body, let statement = initBody.statements.onlyElement?.item,
              let assignment = statement.as(SequenceExprSyntax.self), assignment.elements.count == 3,
              let target = assignment.elements.first?.as(MemberAccessExprSyntax.self),
              target.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self",
              target.declName.baseName.text == field.text,
              assignment.elements.dropFirst().first?.is(AssignmentExprSyntax.self) == true,
              let initReference = assignment.elements.last?.as(DeclReferenceExprSyntax.self),
              initReference.baseName.text == (initParameter.secondName ?? initParameter.firstName).text,
              let render = members[2].decl.as(FunctionDeclSyntax.self), render.name.text == "render",
              render.modifiers.isEmpty, render.signature.effectSpecifiers?.asyncSpecifier == nil,
              let parameter = render.signature.parameterClause.parameters.onlyElement,
              parameter.firstName.text == "_", let parameterName = parameter.secondName,
              let context = parameter.type.as(IdentifierTypeSyntax.self), context.name.text == "LeafContext",
              render.signature.returnClause?.type.trimmedDescription == "LeafData",
              let body = render.body, body.statements.count == 2,
              let first = body.statements.first?.item.as(ExpressionStmtSyntax.self),
              let branch = first.expression.as(IfExprSyntax.self), branch.elseBody == nil,
              let condition = branch.conditions.onlyElement?.condition.as(DeclReferenceExprSyntax.self),
              condition.baseName.text == field.text,
              let safeReturn = branch.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self),
              let safeCall = safeReturn.expression?.as(FunctionCallExprSyntax.self),
              let safeOutput = safeCall.calledExpression.as(MemberAccessExprSyntax.self),
              safeOutput.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "LeafData",
              safeOutput.declName.baseName.text == "string",
              let safeString = safeCall.arguments.onlyElement?.expression.as(StringLiteralExprSyntax.self),
              safeString.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }),
              let rawReturn = body.statements.last?.item.as(ReturnStmtSyntax.self),
              let rawCall = rawReturn.expression?.as(FunctionCallExprSyntax.self),
              let output = rawCall.calledExpression.as(MemberAccessExprSyntax.self),
              output.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "LeafData",
              output.declName.baseName.text == "string",
              let value = rawCall.arguments.onlyElement?.expression.as(MemberAccessExprSyntax.self),
              value.declName.baseName.text == "string",
              let subscriptCall = value.base?.as(SubscriptCallExprSyntax.self),
              subscriptCall.arguments.onlyElement?.expression.is(IntegerLiteralExprSyntax.self) == true,
              let parameters = subscriptCall.calledExpression.as(MemberAccessExprSyntax.self),
              parameters.declName.baseName.text == "parameters",
              let reference = parameters.base?.as(DeclReferenceExprSyntax.self),
              reference.baseName.text == parameterName.text
        else { return }
        tags.append(Tag(name: node.name.text, declaration: node.name.positionAfterSkippingLeadingTrivia,
                        marker: marker.name.positionAfterSkippingLeadingTrivia,
                        initializer: initializer.initKeyword.positionAfterSkippingLeadingTrivia,
                        label: initParameter.firstName.text,
                        initParameter: (initParameter.secondName ?? initParameter.firstName)
                            .positionAfterSkippingLeadingTrivia,
                        initReference: initReference.baseName.positionAfterSkippingLeadingTrivia,
                        assignmentField: target.declName.positionAfterSkippingLeadingTrivia,
                        context: context.name.positionAfterSkippingLeadingTrivia,
                        parameter: parameterName.positionAfterSkippingLeadingTrivia,
                        reference: reference.baseName.positionAfterSkippingLeadingTrivia,
                        field: field.positionAfterSkippingLeadingTrivia,
                        condition: condition.baseName.positionAfterSkippingLeadingTrivia,
                        output: output.declName.positionAfterSkippingLeadingTrivia,
                        safeOutput: safeOutput.declName.positionAfterSkippingLeadingTrivia,
                        parameters: parameters.declName.positionAfterSkippingLeadingTrivia,
                        value: value.declName.positionAfterSkippingLeadingTrivia))
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard let function = unconditionalFunction(node),
              let renderer = node.calledExpression.as(DeclReferenceExprSyntax.self),
              renderer.baseName.text == "LeafRenderer",
              let dictionary = node.arguments.first(where: { $0.label?.text == "tags" })?
                .expression.as(DictionaryExprSyntax.self),
              case let .elements(elements) = dictionary.content else { return }
        for element in elements {
            guard let key = element.key.as(StringLiteralExprSyntax.self),
                  key.segments.count == 1, key.segments.first?.is(StringSegmentSyntax.self) == true,
                  let call = element.value.as(FunctionCallExprSyntax.self),
                  let constructor = call.calledExpression.as(DeclReferenceExprSyntax.self),
                  call.trailingClosure == nil else { continue }
            if !call.arguments.isEmpty {
                guard let argument = call.arguments.onlyElement, argument.label != nil,
                      argument.expression.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind == .keyword(.false)
                else { continue }
            }
            registrations.append(Registration(name: constructor.baseName.text,
                                              function: function,
                                              renderer: renderer.baseName.positionAfterSkippingLeadingTrivia,
                                              constructor: constructor.baseName.positionAfterSkippingLeadingTrivia,
                                              label: call.arguments.first?.label?.text))
        }
    }

    private func unconditionalFunction(_ node: FunctionCallExprSyntax) -> AbsolutePosition? {
        var current = node.parent
        var registration: AbsolutePosition?
        while let ancestor = current {
            if let item = ancestor.as(CodeBlockItemSyntax.self),
               let list = item.parent?.as(CodeBlockItemListSyntax.self),
               list.prefix(while: { $0.position < item.position }).contains(where: {
                   !isNonExecutingDeclaration($0)
               }) {
                return nil
            }
            if let function = ancestor.as(FunctionDeclSyntax.self), registration == nil {
                registration = function.name.positionAfterSkippingLeadingTrivia
            }
            if ancestor.is(FunctionCallExprSyntax.self) ||
                ancestor.is(IfExprSyntax.self) || ancestor.is(GuardStmtSyntax.self) ||
                ancestor.is(SwitchExprSyntax.self) || ancestor.is(ForStmtSyntax.self) ||
                ancestor.is(WhileStmtSyntax.self) || ancestor.is(RepeatStmtSyntax.self) ||
                ancestor.is(ClosureExprSyntax.self) || ancestor.is(IfConfigDeclSyntax.self) {
                return nil
            }
            current = ancestor.parent
        }
        return registration
    }

    private func isNonExecutingDeclaration(_ item: CodeBlockItemSyntax) -> Bool {
        item.item.as(DeclSyntax.self) != nil && !item.item.is(VariableDeclSyntax.self)
    }
}
