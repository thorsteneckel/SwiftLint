import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RepeatedDictionaryLookupRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "repeated_dictionary_lookup",
        name: "Repeated Dictionary Lookup",
        description: "Bind a dictionary value once when a membership check immediately precedes the same read",
        rationale: """
            Optional binding checks for a key and retrieves its value in one subscript operation. When the
            dictionary stores optional values, a present nil still enters the successful branch. The analyzer
            checks both original lookups and type-checks the bound value in the original result context.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func read(_ map: [Int: Int], key: Int) -> Int { map[key] ?? 0 }",
            "func read(_ map: [Int: Int], key: Int) -> Int? { if map[key] != nil { return map[0] }; return nil }",
        ]),
        triggeringExamples: #examples([
            "func f(_ d: [Int: Int], k: Int) -> Int { ↓if d.keys.contains(k) { return d[k]! }; return 0 }",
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
        let finder = DictionaryReadVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard let reason = candidate.reason(types, bytes: bytes, file: file, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.keyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private struct DictionaryRead {
    let keyword: TokenSyntax
    let condition: ConditionElementSyntax.Condition
    let lookup: CollectionMemberLookup
    let comparison: TokenSyntax?
    let read: SubscriptCallExprSyntax
    let expression: ExprSyntax
    let callee: TokenSyntax?
    let scope: Syntax

    func reason(
        _ types: SourceKitExpressionTypes,
        bytes: [UInt8],
        file: SwiftLintFile,
        arguments: [String]
    ) -> String? {
        guard let path = file.path, let access = CollectionMemberLookup(read), lookup.dictionary,
              lookup.matches(access, comparison: comparison, types: types, file: file, arguments: arguments),
              let optional = types[read], optional.hasPrefix("Swift.Optional<"),
              CollectionMemberLookup.hasScalarValue(optional), let expected = types[expression],
              lookup.base.baseName.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments) ||
                  MutableLocalBinding(lookup.base, file: file, path: path, arguments: arguments) != nil,
              callee.map({ isImmediateCall($0, file: file, path: path, arguments: arguments) }) != false
        else { return nil }
        let existing = condition.as(OptionalBindingConditionSyntax.self)?.pattern.as(IdentifierPatternSyntax.self)?
            .identifier.text
        // A named index may be used later, and is a different value from the element.
        if existing != nil, !lookup.readsValue {
            return nil
        }
        let value = existing ?? freshName()
        let replacement = expression.is(ForceUnwrapExprSyntax.self) ? value : "Swift.Optional.some(\(value))"
        let binding = existing == nil ? "let \(value) = \(read.trimmedDescription)" : nil
        let pattern = condition.as(OptionalBindingConditionSyntax.self)?.pattern
        let position = pattern?.positionAfterSkippingLeadingTrivia.utf8Offset
        let plan = BindingPreview(condition: binding, declaration: position, replacement: replacement,
                                  expected: expected, optional: optional)
        guard verifies(plan, bytes: bytes, path: path, arguments: arguments) else { return nil }
        if let binding {
            return "Use `\(keyword.text) \(binding)` and read `\(replacement)` in its success branch"
        }
        return "Reuse `\(replacement)` from the existing optional binding"
    }

    private func freshName() -> String {
        let backticks = CharacterSet(charactersIn: "`")
        let identifiers = Set(scope.tokens(viewMode: .sourceAccurate).map { $0.text.trimmingCharacters(in: backticks) })
        if !identifiers.contains("value") {
            return "value"
        }
        var name = "storedValue"
        var suffix = 2
        while identifiers.contains(name) {
            name = "storedValue\(suffix)"
            suffix += 1
        }
        return name
    }

    private func isImmediateCall(_ token: TokenSyntax, file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        if token.refersToStandardLibrarySymbol(
            named: "print(_:separator:terminator:)", in: path, compilerArguments: arguments
        ) {
            return true
        }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.function.free") == true,
              path.matchesSourceKitFilePath(info["key.filepath"] as? String), let offset = info["key.offset"] as? Int64,
              let name = file.syntaxTree.token(at: AbsolutePosition(utf8Offset: Int(offset))),
              let decl = name.parent?.as(FunctionDeclSyntax.self),
              let parameter = decl.signature.parameterClause.parameters.onlyElement
        else { return false }
        return parameter.attributes.isEmpty && parameter.type.as(AttributedTypeSyntax.self)?.attributes.isEmpty != false
    }

    private struct BindingPreview {
        let condition: String?
        let declaration: Int?
        let replacement: String
        let expected: String
        let optional: String
    }

    private func verifies(_ plan: BindingPreview, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let left = condition.positionAfterSkippingLeadingTrivia.utf8Offset
        let right = condition.endPositionBeforeTrailingTrivia.utf8Offset
        guard right <= start, end <= bytes.count,
              let expr = Parser.parse(source: plan.replacement).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: plan.replacement.utf8)
        var offset = start
        var position = plan.declaration
        var bound: SubscriptCallExprSyntax?
        if let binding = plan.condition {
            let text = read.trimmedDescription
            guard let access = Parser.parse(source: text).statements.onlyElement?.item.as(SubscriptCallExprSyntax.self)
            else { return false }
            bound = access.detached.with(\.leadingTrivia, .spaces(left + binding.utf8.count - text.utf8.count))
            position = left + "let ".utf8.count
            preview.replaceSubrange(left..<right, with: binding.utf8)
            offset += binding.utf8.count - (right - left)
        }
        guard let position, let source = String(bytes: preview, encoding: .utf8) else { return false }
        let proposed = expr.detached.with(\.leadingTrivia, .spaces(offset))
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            let revised = SourceKitExpressionTypes(file: file, compilerArguments: args)
            guard revised[proposed] == plan.expected else { return false }
            if let bound {
                guard revised[bound] == plan.optional,
                      bound.leftSquare.refersToStandardLibrarySymbol(
                          named: "subscript(_:)", in: file, compilerArguments: args
                      )
                else { return false }
            }
            let value: ExprSyntax
            if let call = proposed.as(FunctionCallExprSyntax.self) {
                guard let name = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                      name.refersToStandardLibrarySymbol(named: "some(_:)", in: file, compilerArguments: args),
                      let argument = call.arguments.onlyElement else { return false }
                value = argument.expression
            } else {
                value = proposed
            }
            let reference = Request.cursorInfoWithoutSymbolGraph(
                file: file.filepath, offset: ByteCount(value.positionAfterSkippingLeadingTrivia), arguments: args
            )
            guard let target = try? reference.sendIfNotDisabled() else { return false }
            return file.matchesSourceKitFilePath(target["key.filepath"] as? String) &&
                target["key.offset"] as? Int64 == Int64(position)
        }
    }
}

private final class DictionaryReadVisitor: SyntaxVisitor {
    var candidates = [DictionaryRead]()

    override func visitPost(_ node: IfExprSyntax) {
        guard !node.hasError, let item = node.body.statements.first else { return }
        collect(node.ifKeyword, node.conditions, item: item, scope: Syntax(node.body))
    }

    override func visitPost(_ node: CodeBlockItemListSyntax) {
        for (statement, next) in zip(node, node.dropFirst()) {
            guard let check = statement.item.as(GuardStmtSyntax.self), !check.hasError else { continue }
            collect(check.guardKeyword, check.conditions, item: next, scope: Syntax(node))
        }
    }

    private func collect(
        _ keyword: TokenSyntax, _ conditions: ConditionElementListSyntax, item: CodeBlockItemSyntax, scope: Syntax
    ) {
        guard let condition = conditions.onlyElement?.condition,
              let (lookup, comparison) = CollectionMemberLookup.check(condition),
              let (expression, callee) = firstRead(item) else { return }
        let source = expression.as(ForceUnwrapExprSyntax.self)?.expression ?? expression
        guard let read = source.as(SubscriptCallExprSyntax.self) else { return }
        candidates.append(DictionaryRead(keyword: keyword, condition: condition, lookup: lookup, comparison: comparison,
                                         read: read, expression: expression, callee: callee, scope: scope))
    }

    private func firstRead(_ item: CodeBlockItemSyntax) -> (ExprSyntax, TokenSyntax?)? {
        if let value = item.item.as(ReturnStmtSyntax.self)?.expression {
            return (value, nil)
        }
        if let decl = item.item.as(VariableDeclSyntax.self), decl.attributes.isEmpty, decl.modifiers.isEmpty,
           let binding = decl.bindings.onlyElement, binding.accessorBlock == nil,
           let value = binding.initializer?.value {
            return (value, nil)
        }
        guard let expression = item.item.as(ExprSyntax.self) else { return nil }
        if let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
           let function = call.calledExpression.as(DeclReferenceExprSyntax.self),
           let arg = call.arguments.onlyElement {
            return (arg.expression, function.baseName)
        }
        return (expression, nil)
    }
}
