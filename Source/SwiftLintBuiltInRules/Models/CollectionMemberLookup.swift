import Foundation
import SwiftLintCore
import SwiftSyntax

/// Resolves a membership condition and a second operation on the same plain scalar key.
struct CollectionMemberLookup {
    typealias Symbol = (TokenSyntax, String)

    let base: DeclReferenceExprSyntax
    let key: ExprSyntax
    let symbols: [Symbol]
    let dictionary: Bool
    var readsValue = false

    init?(_ call: FunctionCallExprSyntax, named name: String, label: String?, dictionary: Bool) {
        guard call.trailingClosure == nil, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let first = call.arguments.onlyElement, first.label?.text == label, member.declName.baseName.text == name
        else { return nil }
        let method = (member.declName.baseName, name + "(" + (label ?? "_") + ":)")
        if let keys = member.base?.as(MemberAccessExprSyntax.self), dictionary, name == "contains",
           keys.declName.baseName.text == "keys", let reference = keys.base?.as(DeclReferenceExprSyntax.self) {
            base = reference
            symbols = [(keys.declName.baseName, "keys"), method]
        } else {
            guard let reference = member.base?.as(DeclReferenceExprSyntax.self) else { return nil }
            base = reference
            symbols = [method]
        }
        key = first.expression
        self.dictionary = dictionary
    }

    init?(_ call: SubscriptCallExprSyntax) {
        guard let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
              let argument = call.arguments.onlyElement, argument.label == nil else { return nil }
        base = reference
        key = argument.expression
        symbols = [(call.leftSquare, "subscript(_:)")]
        dictionary = true
        readsValue = true
    }

    func matches(
        _ other: Self,
        comparison: TokenSyntax?,
        types: SourceKitExpressionTypes,
        file: SwiftLintFile,
        arguments: [String]
    ) -> Bool {
        guard let path = file.path, dictionary == other.dictionary, base.baseName.text == other.base.baseName.text,
              key.trimmedDescription == other.key.trimmedDescription,
              let keyType = types[key], StandardScalarTypes.names.contains(keyType), types[other.key] == keyType,
              let type = types[base], types[other.base] == type,
              stableKey(file: file, path: path, arguments: arguments) else { return false }
        if dictionary {
            let prefix = "Swift.Dictionary<\(keyType), "
            guard type.hasPrefix(prefix), type.hasSuffix(">") else { return false }
            if readsValue {
                // A custom bridged value can run user code when the membership test retrieves it.
                guard Self.hasScalarValue(String(type.dropFirst(prefix.count).dropLast())) else { return false }
            }
        } else if type != "Swift.Set<\(keyType)>" {
            return false
        }
        let selected = symbols + other.symbols + (comparison.map { [($0, "!=(_:_:)")] } ?? [])
        return selected.allSatisfy { token, name in
            token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
        }
    }

    static func hasScalarValue(_ type: String) -> Bool {
        var value = type[...]
        while value.hasPrefix("Swift.Optional<"), value.hasSuffix(">") {
            value = value.dropFirst("Swift.Optional<".count).dropLast()
        }
        return StandardScalarTypes.names.contains(String(value))
    }

    private func stableKey(file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        if let identifier = key.as(DeclReferenceExprSyntax.self) {
            return identifier.baseName.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments)
        }
        if let string = key.as(StringLiteralExprSyntax.self) {
            return string.openingQuote.tokenKind == .stringQuote &&
                string.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
        }
        return key.is(BooleanLiteralExprSyntax.self) || key.is(IntegerLiteralExprSyntax.self) ||
            key.is(FloatLiteralExprSyntax.self)
    }

    static func check(_ condition: ConditionElementSyntax.Condition) -> (Self, TokenSyntax?)? {
        if let binding = condition.as(OptionalBindingConditionSyntax.self),
           binding.typeAnnotation == nil,
           let expression = binding.initializer?.value, let membership = optionalLookup(expression) {
            if binding.pattern.trimmedDescription == "_" {
                return (membership, nil)
            }
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return nil }
            let backticks = CharacterSet(charactersIn: "`")
            let references = [membership.base.baseName.text, membership.key.trimmedDescription]
            guard !references.contains(where: {
                $0.trimmingCharacters(in: backticks) == name.trimmingCharacters(in: backticks)
            }) else { return nil }
            return (membership, nil)
        }
        guard let expr = condition.as(ExprSyntax.self) else { return nil }
        if let call = expr.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           let membership = Self(
               call, named: "contains", label: nil, dictionary: member.base?.is(MemberAccessExprSyntax.self) == true
           ) {
            return (membership, nil)
        }
        guard let comparison = expr.as(InfixOperatorExprSyntax.self),
              let operand = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              operand.text == "!=" else { return nil }
        if comparison.rightOperand.is(NilLiteralExprSyntax.self), let lookup = optionalLookup(comparison.leftOperand) {
            return (lookup, operand)
        }
        if comparison.leftOperand.is(NilLiteralExprSyntax.self), let lookup = optionalLookup(comparison.rightOperand) {
            return (lookup, operand)
        }
        return nil
    }

    private static func optionalLookup(_ expression: ExprSyntax) -> Self? {
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) {
            return Self(subscriptCall)
        }
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
        return Self(call, named: "index", label: "forKey", dictionary: true)
    }
}
