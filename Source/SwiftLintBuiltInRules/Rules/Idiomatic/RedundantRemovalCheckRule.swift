import Foundation
import SwiftLintCore
import SwiftSyntax

struct RedundantRemovalCheckRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_removal_check",
        name: "Redundant Removal Check",
        description: "Remove the member directly when a membership check only guards its removal",
        rationale: """
            A Swift set or dictionary leaves a missing member alone. Its remove method returns the removed
            element or value, which can be inspected when needed. A dictionary's outer optional distinguishes
            a missing key from a stored nil. The analyzer checks the selected operations, plain mutable
            bindings and stable scalar keys so skipping the extra lookup preserves program behavior.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func clear(_ ids: inout Set<Int>, id: Int) { if ids.contains(id) { print(id); ids.remove(id) } }",
            "func clear(_ ids: inout Set<Int>, id: Int) { ids.remove(id) }",
        ]),
        triggeringExamples: #examples([
            "func clear(_ ids: inout Set<Int>, id: Int) { ↓if ids.contains(id) { ids.remove(id) } }",
            "func clear(_ map: inout [Int: Int?]) { ↓if map[1] != nil { map.removeValue(forKey: 1) } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let finder = RemovalVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(types, file: file, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.position)
            let reason = "Remove the member directly with `\(candidate.directRemoval)`"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private struct MemberLookup {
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
}

private struct GuardedRemoval {
    let membership: MemberLookup
    let removal: MemberLookup
    let comparison: TokenSyntax?
    let position: AbsolutePosition
    let directRemoval: String

    func matches(_ types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        guard membership.dictionary == removal.dictionary, membership.base.baseName.text == removal.base.baseName.text,
              membership.key.trimmedDescription == removal.key.trimmedDescription,
              let key = types[membership.key], StandardScalarTypes.names.contains(key), types[removal.key] == key,
              let type = types[membership.base], types[removal.base] == type,
              MutableLocalBinding(membership.base, file: file, path: path, arguments: arguments) != nil,
              stableKey(file: file, path: path, arguments: arguments) else { return false }
        if membership.dictionary {
            let prefix = "Swift.Dictionary<\(key), "
            guard type.hasPrefix(prefix), type.hasSuffix(">") else { return false }
            if membership.readsValue {
                // A custom bridged value can run user code when the membership test retrieves it.
                var value = type.dropFirst(prefix.count).dropLast()
                while value.hasPrefix("Swift.Optional<"), value.hasSuffix(">") {
                    value = value.dropFirst("Swift.Optional<".count).dropLast()
                }
                guard StandardScalarTypes.names.contains(String(value)) else { return false }
            }
        } else if type != "Swift.Set<\(key)>" {
            return false
        }
        let symbols = membership.symbols + removal.symbols + (comparison.map { [($0, "!=(_:_:)")] } ?? [])
        return symbols.allSatisfy { token, name in
            token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
        }
    }

    private func stableKey(file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        let key = membership.key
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
}

private final class RemovalVisitor: SyntaxVisitor {
    var candidates = [GuardedRemoval]()

    override func visitPost(_ node: IfExprSyntax) {
        guard !node.hasError, node.elseBody == nil,
              node.parent?.as(ExpressionStmtSyntax.self)?.parent?.is(CodeBlockItemSyntax.self) == true,
              let condition = node.conditions.onlyElement?.condition,
              let (membership, comparison) = check(condition),
              let statement = node.body.statements.onlyElement?.item.as(ExprSyntax.self),
              let (removal, direct) = remove(statement) else { return }
        let position = node.ifKeyword.positionAfterSkippingLeadingTrivia
        candidates.append(GuardedRemoval(membership: membership, removal: removal, comparison: comparison,
                                         position: position, directRemoval: direct))
    }

    private func check(_ condition: ConditionElementSyntax.Condition) -> (MemberLookup, TokenSyntax?)? {
        if let binding = condition.as(OptionalBindingConditionSyntax.self),
           binding.typeAnnotation == nil,
           let expression = binding.initializer?.value, let membership = optionalLookup(expression) {
            if binding.pattern.trimmedDescription == "_" { return (membership, nil) }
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
           let membership = MemberLookup(call, named: "contains", label: nil,
                                         dictionary: member.base?.is(MemberAccessExprSyntax.self) == true) {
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

    private func optionalLookup(_ expression: ExprSyntax) -> MemberLookup? {
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) { return MemberLookup(subscriptCall) }
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
        return MemberLookup(call, named: "index", label: "forKey", dictionary: true)
    }

    private func remove(_ expression: ExprSyntax) -> (MemberLookup, String)? {
        let call: FunctionCallExprSyntax?
        if let assignment = expression.as(InfixOperatorExprSyntax.self),
           assignment.operator.is(AssignmentExprSyntax.self) {
            if assignment.rightOperand.is(NilLiteralExprSyntax.self),
               let access = assignment.leftOperand.as(SubscriptCallExprSyntax.self), let member = MemberLookup(access) {
                return (member, expression.trimmedDescription)
            }
            guard assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) else { return nil }
            call = assignment.rightOperand.as(FunctionCallExprSyntax.self)
        } else {
            call = expression.as(FunctionCallExprSyntax.self)
        }
        guard let call,
              let member = MemberLookup(call, named: "remove", label: nil, dictionary: false) ??
                  MemberLookup(call, named: "removeValue", label: "forKey", dictionary: true) else { return nil }
        return (member, "_ = " + call.trimmedDescription)
    }
}
