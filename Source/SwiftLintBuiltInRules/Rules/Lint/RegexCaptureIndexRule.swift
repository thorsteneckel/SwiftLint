import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RegexCaptureIndexRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "regex_capture_index",
        name: "Regex Capture Index",
        description: "Use a capture index provided by the originating Foundation regex",
        rationale: """
            NSTextCheckingResult.range(at:) accepts zero for the entire match and one through
            numberOfCaptureGroups for captures. An optional group still occupies an index even
            when it did not participate in the match. The rule checks a constant integer at a
            firstMatch call and follows immutable local bindings in the same code block.
            It recognizes the Foundation initializer by name and compiles its static pattern and
            options with the host's Foundation engine. Other match producers, mutable bindings,
            dynamic patterns and computed indices are skipped.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            let regex = try NSRegularExpression(pattern: "(a)?")
            let match = regex.firstMatch(in: text, range: range)
            let group = match?.range(at: 1)
            """,
            #"let group = otherMatch.range(at: 12)"#,
        ]),
        triggeringExamples: #examples([
            """
            let regex = try Foundation.NSRegularExpression(pattern: "(a)")
            let match = regex.firstMatch(in: text, range: range)
            let group = match?.range(at: ↓2)
            """,
            """
            let regex = try NSRegularExpression(pattern: "(?:a)")
            let group = regex.firstMatch(in: text, range: range)?.range(at: ↓1)
            """,
        ])
    )
}

private extension RegexCaptureIndexRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let index = invalidCaptureIndex(in: node) else { return }
            violations.append(index.positionAfterSkippingLeadingTrivia)
        }
    }
}

private func invalidCaptureIndex(in call: FunctionCallExprSyntax) -> ExprSyntax? {
    guard !call.hasError, call.arguments.count == 1, let argument = call.arguments.first,
          argument.label?.text == "at", let index = integerValue(argument.expression), index != 0,
          let range = call.calledExpression.as(MemberAccessExprSyntax.self), range.declName.baseName.text == "range",
          let result = range.base.flatMap(originatingCall),
          let match = result.calledExpression.as(MemberAccessExprSyntax.self),
          match.declName.baseName.text == "firstMatch",
          [["in", "range"], ["in", "options", "range"]].contains(result.arguments.map { $0.label?.text }),
          let constructor = match.base.flatMap(originatingCall),
          let pattern = StaticRegexPattern(constructor, allowedOptions: StaticRegexPattern.allICUOptions),
          let count = pattern.foundationCaptureCount, index < 0 || index > count else { return nil }
    return argument.expression
}

private func integerValue(_ expression: ExprSyntax) -> Int? {
    if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "-" {
        return prefix.expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue.map { -$0 }
    }
    return expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue
}

private func originatingCall(_ base: ExprSyntax) -> FunctionCallExprSyntax? {
    var current = base
    while let next = underlyingExpression(current) {
        current = next
    }
    return current.as(FunctionCallExprSyntax.self)
}

private func underlyingExpression(_ expression: ExprSyntax) -> ExprSyntax? {
    if let optional = expression.as(OptionalChainingExprSyntax.self) {
        return optional.expression
    }
    if let forced = expression.as(ForceUnwrapExprSyntax.self) {
        return forced.expression
    }
    if let attempt = expression.as(TryExprSyntax.self) {
        return attempt.expression
    }
    if let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1 {
        return tuple.elements.first?.expression
    }
    guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName.text else { return nil }
    var ancestor: Syntax? = Syntax(expression)
    while let node = ancestor {
        if let item = node.as(CodeBlockItemSyntax.self), let siblings = node.parent?.as(CodeBlockItemListSyntax.self) {
            return previousInitializer(of: name, before: item, in: siblings)
        }
        ancestor = node.parent
    }
    return nil
}

private func previousInitializer(of name: String,
                                 before use: CodeBlockItemSyntax,
                                 in siblings: CodeBlockItemListSyntax) -> ExprSyntax? {
    for previous in siblings.prefix(while: { $0.id != use.id }).reversed() {
        if previous.item.is(IfConfigDeclSyntax.self) {
            return nil
        }
        if let declaration = previous.item.as(VariableDeclSyntax.self),
           let binding = declaration.bindings.first(where: {
               $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name
           }) {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), binding.accessorBlock == nil,
                  declaration.attributes.isEmpty else { return nil }
            return binding.initializer?.value
        }
        if let guardStatement = previous.item.as(GuardStmtSyntax.self),
           let binding = guardStatement.conditions.compactMap({ $0.condition.as(OptionalBindingConditionSyntax.self) })
               .last(where: { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name }) {
            guard binding.bindingSpecifier.tokenKind == .keyword(.let) else { return nil }
            return binding.initializer?.value
        }
    }
    return nil
}
