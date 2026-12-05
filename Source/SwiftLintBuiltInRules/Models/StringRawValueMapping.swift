import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A one-to-one mapping between payload-free enum cases and literal Swift strings.
struct StringRawValueMapping {
    struct Entry {
        let name: TokenSyntax
        let literal: StringLiteralExprSyntax
    }

    let declaration: EnumDeclSyntax
    let entries: [Entry]
    let initializer: InitializerDeclSyntax
    let subject: TokenSyntax
    let patternLiterals: [StringLiteralExprSyntax]

    init?(_ declaration: EnumDeclSyntax) {
        guard declaration.attributes.isEmpty,
              declaration.modifiers.allSatisfy({ ["private", "fileprivate", "internal"].contains($0.name.text) }),
              declaration.genericParameterClause == nil, declaration.genericWhereClause == nil,
              declaration.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
              let inherited = declaration.inheritanceClause?.inheritedTypes.onlyElement?.type,
              ["Swift.RawRepresentable", "RawRepresentable"].contains(inherited.trimmedDescription),
              !declaration.hasInteriorComments else { return nil }

        let members = declaration.memberBlock.members
        let cases = members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
        guard members.count == cases.count + 2,
              let property = members.compactMap({ $0.decl.as(VariableDeclSyntax.self) }).onlyElement,
              let initializer = members.compactMap({ $0.decl.as(InitializerDeclSyntax.self) }).onlyElement,
              let forward = Self.rawValueBranches(property), let reverse = Self.initializerBranches(initializer)
        else { return nil }
        let names = cases.flatMap(\.elements)
        guard names.count >= 2, cases.allSatisfy({ $0.attributes.isEmpty && $0.modifiers.isEmpty }),
              names.allSatisfy({ $0.parameterClause == nil && $0.rawValue == nil }),
              forward.count == names.count, reverse.cases.count == names.count else { return nil }

        var entries = [Entry]()
        var values = Set<String>()
        for item in names {
            let key = Array(item.name.text.utf8)
            guard let literal = forward[key], let value = literal.representedLiteralValue,
                  let inverse = reverse.cases[key]?.representedLiteralValue, value.utf8.elementsEqual(inverse.utf8),
                  values.insert(value).inserted else { return nil }
            entries.append(Entry(name: item.name, literal: literal))
        }
        self.declaration = declaration
        self.entries = entries
        self.initializer = initializer
        subject = reverse.subject
        patternLiterals = names.compactMap { reverse.cases[Array($0.name.text.utf8)] }
    }

    private typealias Branches = [[UInt8]: StringLiteralExprSyntax]

    private static func rawValueBranches(_ property: VariableDeclSyntax) -> Branches? {
        guard property.attributes.isEmpty, property.modifiers.isEmpty,
              let binding = property.bindings.onlyElement, binding.initializer == nil,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "rawValue",
              let type = binding.typeAnnotation?.type, ["Swift.String", "String"].contains(type.trimmedDescription),
              let body = binding.accessorBlock?.accessors.as(CodeBlockItemListSyntax.self),
              let statement = body.switchExpression,
              statement.subject.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { return nil }
        var values = Branches()
        for element in statement.cases {
            guard let branch = element.as(SwitchCaseSyntax.self), let name = branch.patternExpression?.caseName,
                  let body = branch.statements.onlyElement,
                  let expr = body.item.as(ReturnStmtSyntax.self)?.expression ?? body.item.as(ExprSyntax.self),
                  let literal = expr.as(StringLiteralExprSyntax.self),
                  values.updateValue(literal, forKey: Array(name.text.utf8)) == nil else { return nil }
        }
        return values
    }

    private static func initializerBranches(
        _ initializer: InitializerDeclSyntax
    ) -> (subject: TokenSyntax, cases: Branches)? {
        guard initializer.optionalMark?.text == "?", initializer.attributes.isEmpty, initializer.modifiers.isEmpty,
              initializer.genericParameterClause == nil, initializer.genericWhereClause == nil,
              initializer.signature.effectSpecifiers == nil,
              let parameter = initializer.signature.parameterClause.parameters.onlyElement,
              parameter.firstName.text == "rawValue", parameter.attributes.isEmpty, parameter.modifiers.isEmpty,
              parameter.defaultValue == nil, parameter.ellipsis == nil,
              ["Swift.String", "String"].contains(parameter.type.trimmedDescription),
              let statement = initializer.body?.statements.switchExpression,
              let subject = statement.subject.as(DeclReferenceExprSyntax.self)?.baseName,
              subject.text.utf8.elementsEqual((parameter.secondName ?? parameter.firstName).text.utf8),
              let fallback = statement.cases.last?.as(SwitchCaseSyntax.self), fallback.attribute == nil,
              fallback.label.is(SwitchDefaultLabelSyntax.self),
              let fallbackReturn = fallback.statements.onlyElement?.item.as(ReturnStmtSyntax.self),
              fallbackReturn.expression?.is(NilLiteralExprSyntax.self) == true
        else { return nil }

        var values = Branches()
        for element in statement.cases.dropLast() {
            guard let branch = element.as(SwitchCaseSyntax.self),
                  let literal = branch.patternExpression?.as(StringLiteralExprSyntax.self),
                  let assignment = branch.statements.onlyElement?.item.as(InfixOperatorExprSyntax.self),
                  assignment.operator.is(AssignmentExprSyntax.self),
                  assignment.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == "self",
                  let name = assignment.rightOperand.caseName,
                  values.updateValue(literal, forKey: Array(name.text.utf8)) == nil else { return nil }
        }
        return (subject, values)
    }
}

private extension EnumDeclSyntax {
    var hasInteriorComments: Bool {
        let tokens = Array(tokens(viewMode: .sourceAccurate))
        return tokens.dropFirst().contains(where: \.leadingTrivia.containsComments) ||
            tokens.dropLast().contains(where: \.trailingTrivia.containsComments)
    }
}

private extension CodeBlockItemListSyntax {
    var switchExpression: SwitchExprSyntax? {
        guard let item = onlyElement?.item else { return nil }
        return item.as(ExpressionStmtSyntax.self)?.expression.as(SwitchExprSyntax.self) ??
            item.as(ReturnStmtSyntax.self)?.expression?.as(SwitchExprSyntax.self)
    }
}

private extension SwitchCaseSyntax {
    var patternExpression: ExprSyntax? {
        guard attribute == nil, let item = label.as(SwitchCaseLabelSyntax.self)?.caseItems.onlyElement,
              item.whereClause == nil else { return nil }
        return item.pattern.as(ExpressionPatternSyntax.self)?.expression
    }
}

private extension ExprSyntax {
    var caseName: TokenSyntax? {
        guard let member = `as`(MemberAccessExprSyntax.self), member.base == nil,
              member.declName.argumentNames == nil else { return nil }
        return member.declName.baseName
    }
}
