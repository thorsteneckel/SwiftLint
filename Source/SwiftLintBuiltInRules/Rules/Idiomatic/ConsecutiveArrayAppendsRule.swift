import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ConsecutiveArrayAppendsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "consecutive_array_appends",
        name: "Consecutive Array Appends",
        description: "Group consecutive appends of literal values with append(contentsOf:)",
        rationale: """
            A single array literal shows a group of related values together. The analyzer checks plain local
            arrays of standard-library scalar values, verifies both overloads and preserves statement order.
            Blank lines and comments separate groups. Appending a sequence can change the final capacity,
            so the array must have sufficient reserved storage or only expose its elements and count.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func add(_ values: inout [Int]) { values.append(1); values.append(values.count) }",
            "func count() -> Int { var values = [1]; values.append(2); return values.count }",
        ]),
        triggeringExamples: #examples([
            "func count() -> Int { var values = [1]; ↓values.append(2); values.append(3); return values.count }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = AppendGroupVisitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.groups.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.groups.compactMap { group in
            guard group.matches(types, file: file, path: path, arguments: compilerArguments),
                  let array = types[group.first.base],
                  group.resolvesBulkAppend(arrayType: array, bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: group.first.base.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private struct LiteralAppend {
    let base: DeclReferenceExprSyntax
    let member: TokenSyntax
    let value: ExprSyntax

    init?(_ statement: CodeBlockItemSyntax) {
        guard let call = statement.item.as(FunctionCallExprSyntax.self), !call.hasError, call.trailingClosure == nil,
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "append",
              let base = method.base?.as(DeclReferenceExprSyntax.self),
              let argument = call.arguments.onlyElement, argument.label == nil else { return nil }
        guard !call.trimmed.tokens(viewMode: .sourceAccurate).contains(where: {
            $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
        }) else { return nil }
        let value = argument.expression
        guard value.is(BooleanLiteralExprSyntax.self) || value.is(IntegerLiteralExprSyntax.self) ||
            value.is(FloatLiteralExprSyntax.self) || value.as(PrefixOperatorExprSyntax.self).map({
                ["+", "-"].contains($0.operator.text) &&
                    ($0.expression.is(IntegerLiteralExprSyntax.self) || $0.expression.is(FloatLiteralExprSyntax.self))
            }) == true || value.as(StringLiteralExprSyntax.self).map({
                $0.openingQuote.tokenKind == .stringQuote && $0.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
            }) == true else { return nil }
        self.base = base
        member = method.declName.baseName
        self.value = value
    }
}

private extension ExprSyntax {
    func hasStandardSign(_ types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard let sign = `as`(PrefixOperatorExprSyntax.self)?.operator else { return true }
        if sign.refersToStandardLibrarySymbol(named: sign.text + "(_:)", in: path, compilerArguments: arguments) {
            return true
        }
        // Swift can represent a negative numeric literal as one expression with a type reference at the sign.
        guard sign.text == "-", let scalar = types[self], scalar.hasPrefix("Swift.") else { return false }
        let name = String(scalar.dropFirst("Swift.".count))
        return sign.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
    }
}

private struct AppendGroup {
    let first: LiteralAppend
    let rest: [LiteralAppend]
    let end: AbsolutePosition
    let preceding: ArraySlice<CodeBlockItemSyntax>

    func matches(_ types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        guard let binding = MutableLocalBinding(first.base, file: file, path: path, arguments: arguments),
              let declaration = binding.variable, let element = types[first.value],
              Self.scalarTypes.contains(element), types[first.base] == "Swift.Array<\(element)>" else { return false }
        let calls = [first] + rest
        return calls.allSatisfy { call in
            types[call.value] == element && call.value.hasStandardSign(types, path: path, arguments: arguments) &&
                call.member.refersToStandardLibrarySymbol(named: "append(_:)", in: path, compilerArguments: arguments)
        } && (reservedForGroup(declaration, path: path, arguments: arguments) ||
              storageIsPrivate(declaration, path: path, arguments: arguments))
    }

    private static let scalarTypes: Set = [
        "Swift.Bool", "Swift.Character", "Swift.String", "Swift.Float", "Swift.Double", "Swift.Float16",
        "Swift.Float80",
        "Swift.Int", "Swift.Int8", "Swift.Int16", "Swift.Int32", "Swift.Int64", "Swift.Int128",
        "Swift.UInt", "Swift.UInt8", "Swift.UInt16", "Swift.UInt32", "Swift.UInt64", "Swift.UInt128",
    ]

    private func reservedForGroup(_ declaration: VariableDeclSyntax, path: URL, arguments: [String]) -> Bool {
        guard let reserve = preceding.last?.item.as(FunctionCallExprSyntax.self), reserve.trailingClosure == nil,
              let member = reserve.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "reserveCapacity",
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == first.base.baseName.text,
              let argument = reserve.arguments.onlyElement, argument.label == nil,
              let literal = argument.expression.as(IntegerLiteralExprSyntax.self),
              let capacity = Int(literal.literal.text),
              let previous = preceding.dropLast().last?.item.positionAfterSkippingLeadingTrivia,
              previous == declaration.positionAfterSkippingLeadingTrivia,
              let array = declaration.bindings.onlyElement?.initializer?.value.as(ArrayExprSyntax.self),
              capacity >= array.elements.count + rest.count + 1 else { return false }
        return member.declName.baseName.refersToStandardLibrarySymbol(named: "reserveCapacity(_:)",
                                                                      in: path, compilerArguments: arguments)
    }

    private func storageIsPrivate(_ declaration: VariableDeclSyntax, path: URL, arguments: [String]) -> Bool {
        var scope = declaration.parent
        while let node = scope, !node.is(CodeBlockSyntax.self), !node.is(ClosureExprSyntax.self) { scope = node.parent }
        guard let scope else { return false }
        let range = first.base.positionAfterSkippingLeadingTrivia..<end
        let backticks = CharacterSet(charactersIn: "`")
        let nameText = first.base.baseName.text.trimmingCharacters(in: backticks)
        return scope.tokens(viewMode: .sourceAccurate).allSatisfy { token in
            guard token.text.trimmingCharacters(in: backticks) == nameText,
                  !range.contains(token.positionAfterSkippingLeadingTrivia),
                  token.parent?.is(IdentifierPatternSyntax.self) != true else { return true }
            guard let reference = token.parent?.as(DeclReferenceExprSyntax.self),
                  let member = reference.parent?.as(MemberAccessExprSyntax.self),
                  member.base?.id == reference.id else { return false }
            let name = member.declName.baseName
            let selected: String
            if name.text == "append", let call = member.parent?.as(FunctionCallExprSyntax.self),
               let argument = call.arguments.onlyElement, [nil, "contentsOf"].contains(argument.label?.text) {
                selected = argument.label == nil ? "append(_:)" : "append(contentsOf:)"
            } else {
                guard ["count", "isEmpty", "first", "last"].contains(name.text) else { return false }
                selected = name.text
            }
            return name.refersToStandardLibrarySymbol(named: selected, in: path, compilerArguments: arguments)
        }
    }

    func resolvesBulkAppend(arrayType: String, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        let start = first.base.positionAfterSkippingLeadingTrivia.utf8Offset
        let values = ([first] + rest).map(\.value.trimmedDescription).joined(separator: ", ")
        let replacement = first.base.trimmedDescription + ".append(contentsOf: [\(values)])"
        guard end.utf8Offset <= bytes.count,
              let call = Parser.parse(source: replacement).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let proposed = call.detached.with(\.leadingTrivia, .spaces(start))
        guard let member = proposed.calledExpression.as(MemberAccessExprSyntax.self),
              let array = proposed.arguments.onlyElement?.expression.as(ArrayExprSyntax.self) else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end.utf8Offset, with: replacement.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            let revised = SourceKitExpressionTypes(file: file, compilerArguments: args)
            return revised[proposed] == "()" && revised[array] == arrayType &&
                array.elements.allSatisfy { $0.expression.hasStandardSign(revised, path: file, arguments: args) } &&
                member.declName.baseName.refersToStandardLibrarySymbol(named: "append(contentsOf:)",
                                                                       in: file, compilerArguments: args)
        }
    }
}

private final class AppendGroupVisitor: SyntaxVisitor {
    var groups = [AppendGroup]()

    override func visitPost(_ node: CodeBlockItemListSyntax) {
        let items = Array(node)
        var start = 0
        while start < items.count {
            guard let first = LiteralAppend(items[start]) else { start += 1; continue }
            var rest = [LiteralAppend]()
            var next = start + 1
            while next < items.count, let append = LiteralAppend(items[next]),
                  append.base.baseName.text == first.base.baseName.text,
                  adjacent(items[next - 1], items[next]) {
                rest.append(append)
                next += 1
            }
            if !rest.isEmpty {
                let end = items[next - 1].item.endPositionBeforeTrailingTrivia
                groups.append(AppendGroup(first: first, rest: rest, end: end, preceding: items[..<start]))
            }
            start = next
        }
    }

    private func adjacent(_ left: CodeBlockItemSyntax, _ right: CodeBlockItemSyntax) -> Bool {
        let gap = left.item.trailingTrivia.description + (left.semicolon?.trailingTrivia.description ?? "") +
            right.leadingTrivia.description
        return gap.allSatisfy(\.isWhitespace) && gap.filter(\.isNewline).count <= 1
    }
}
