import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PreferCompactMapForNilFilterRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_compact_map_for_nil_filter",
        name: "Prefer Compact Map for Nil Filter",
        description: "Combine this nil filter and unwrap into one transformation",
        rationale: """
            A filter that only removes nil values followed by a map that only unwraps them can avoid creating an
            intermediate collection. Use compactMap for arrays and compactMapValues to retain dictionary keys.
            The analyzer checks the selected standard library methods, the nil comparison and the exact result
            type of the proposed expression, including nested optionals. Closures use inferred parameter types.
            Dictionaries require standard string, character, Boolean or integer keys. Review dictionary iteration
            order where it matters.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int?]) -> [Int?] { a.filter { $0 != nil } }",
            "func f(_ a: [Int?]) -> [Int] { a.filter { $0 != nil }.map { $0! + 1 } }",
            "func f(_ a: [Int?]) -> [Int] { a.filter { $0 == 1 }.map { $0! } }",
            "func f(_ a: [Int?]) -> [Int] { a.lazy.filter { $0 != nil }.map { $0! } }",
            "func f(_ d: [Int: Int?]) -> [Int] { d.filter { $0.value != nil }.map { $0.value! } }",
            """
            extension Array where Element == Int? {
                func compactMap(_ transform: (Int?) -> Int?) -> [Int] { [42] }
            }
            func f(_ a: [Int?]) -> [Int] { a.filter { $0 != nil }.map { $0! } }
            """,
        ]),
        triggeringExamples: #examples([
            "func f(_ a: [Int?]) -> [Int] { a.↓filter { $0 != nil }.map { $0! } }",
            "func f(_ a: [Int??]) -> [Int?] { a.↓filter { x in x != nil }.map { x in x! } }",
            "func f(_ d: [String: Int?]) -> [String: Int] { d.↓filter { $0.value != nil }.mapValues { $0! } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let candidates = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.candidates)
        guard !candidates.isEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return candidates.compactMap { candidate in
            guard let container = types[candidate.base], candidate.acceptsContainer(container),
                  let result = types[candidate.call], result.hasPrefix(candidate.containerPrefix),
                  candidate.isStandardPipeline(in: path, arguments: compilerArguments),
                  candidate.keepsResultType(result, in: file.contents, path: path, arguments: compilerArguments)
            else { return nil }
            let position = candidate.filter.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: "Use '\(candidate.replacementMethod)' to remove nil values in one pass")
        }
    }

    private struct Candidate {
        let call: FunctionCallExprSyntax
        let base: ExprSyntax
        let filter: TokenSyntax
        let comparison: TokenSyntax
        let map: TokenSyntax

        var usesDictionary: Bool { map.text == "mapValues" }
        var containerPrefix: String { usesDictionary ? "Swift.Dictionary<" : "Swift.Array<" }
        var replacementMethod: String { usesDictionary ? "compactMapValues" : "compactMap" }

        func acceptsContainer(_ type: String) -> Bool {
            guard type.hasPrefix(containerPrefix) else { return false }
            guard usesDictionary else { return true }
            let key = type.dropFirst(containerPrefix.count).prefix { $0 != "," }
            return [
                "Swift.String",
                "Swift.Character",
                "Swift.Bool",
                "Swift.Int",
                "Swift.UInt",
                "Swift.Int8",
                "Swift.UInt8",
                "Swift.Int16",
                "Swift.UInt16",
                "Swift.Int32",
                "Swift.UInt32",
                "Swift.Int64",
                "Swift.UInt64",
                "Swift.Int128",
                "Swift.UInt128",
            ].contains(String(key))
        }

        func isStandardPipeline(in path: URL, arguments: [String]) -> Bool {
            [(filter, "filter(_:)"), (comparison, "!=(_:_:)"), (map, map.text + "(_:)")].allSatisfy {
                $0.refersToStandardLibrarySymbol(named: $1, in: path, compilerArguments: arguments)
            }
        }

        func keepsResultType(_ result: String, in source: String, path: URL, arguments: [String]) -> Bool {
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = call.endPositionBeforeTrailingTrivia.utf8Offset
            let bytes = source.utf8
            guard let lower = bytes.index(bytes.startIndex, offsetBy: start, limitedBy: bytes.endIndex),
                  let upper = bytes.index(bytes.startIndex, offsetBy: end, limitedBy: bytes.endIndex)
            else { return false }
            let prefix = "(" + base.trimmedDescription + ")."
            let replacement = prefix + replacementMethod + " { $0 }"
            var contents = source
            contents.replaceSubrange(lower..<upper, with: replacement)
            return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, args in
                let cursor = Request.cursorInfoWithoutSymbolGraph(
                    file: virtual.filepath, offset: ByteCount(start + prefix.utf8.count), arguments: args
                )
                guard let symbol = try? cursor.sendIfNotDisabled(),
                      symbol["key.modulename"]?.isEqualTo("Swift") == true,
                      symbol["key.name"]?.isEqualTo(replacementMethod + "(_:)") == true,
                      symbol["key.is_system"]?.isEqualTo(true) == true else { return false }
                let types = SourceKitExpressionTypes(file: virtual, compilerArguments: args)
                return types[start..<(start + replacement.utf8.count)] == result
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, let map = node.calledExpression.as(MemberAccessExprSyntax.self),
                  ["map", "mapValues"].contains(map.declName.baseName.text), let unwrap = node.soleClosure,
                  let operand = unwrap.expression?.as(ForceUnwrapExprSyntax.self)?.expression,
                  unwrap.namesParameter(operand), let filterCall = map.base?.as(FunctionCallExprSyntax.self),
                  let filter = filterCall.calledExpression.as(MemberAccessExprSyntax.self),
                  filter.declName.baseName.text == "filter", let base = filter.base,
                  let predicate = filterCall.soleClosure,
                  let comparison = predicate.expression?.as(InfixOperatorExprSyntax.self),
                  let token = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "!=",
                  let value = comparison.comparedWithNil,
                  predicate.checksElement(value, dictionary: map.declName.baseName.text == "mapValues") else { return }
            candidates.append(Candidate(call: node, base: base, filter: filter.declName.baseName, comparison: token,
                                        map: map.declName.baseName))
        }
    }
}

private extension FunctionCallExprSyntax {
    var soleClosure: ClosureExprSyntax? {
        guard additionalTrailingClosures.isEmpty else { return nil }
        if let trailingClosure {
            return arguments.isEmpty ? trailingClosure : nil
        }
        guard let argument = arguments.onlyElement, argument.label == nil else { return nil }
        return argument.expression.as(ClosureExprSyntax.self)
    }
}

private extension InfixOperatorExprSyntax {
    var comparedWithNil: ExprSyntax? {
        if rightOperand.is(NilLiteralExprSyntax.self) {
            return leftOperand
        }
        if leftOperand.is(NilLiteralExprSyntax.self) {
            return rightOperand
        }
        return nil
    }
}

private extension ClosureExprSyntax {
    var expression: ExprSyntax? {
        guard let item = statements.onlyElement?.item else { return nil }
        return item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression
    }

    var parameterNames: [String]? {
        guard let signature else { return ["$0"] }
        guard signature.attributes.isEmpty, signature.capture == nil, signature.effectSpecifiers == nil,
              signature.returnClause == nil else { return nil }
        switch signature.parameterClause {
        case let .simpleInput(parameters): return parameters.map(\.name.text)
        default: return nil
        }
    }

    func namesParameter(_ expression: ExprSyntax) -> Bool {
        guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName.text else { return false }
        return parameterNames?.onlyElement == name
    }

    func checksElement(_ value: ExprSyntax, dictionary: Bool) -> Bool {
        if !dictionary {
            return namesParameter(value)
        }
        if let element = value.as(MemberAccessExprSyntax.self), let base = element.base,
           ["value", "1"].contains(element.declName.baseName.text) {
            return namesParameter(base)
        }
        guard let name = value.as(DeclReferenceExprSyntax.self)?.baseName.text else { return false }
        if signature == nil {
            return name == "$1"
        }
        guard let names = parameterNames, names.count == 2 else { return false }
        return names.last == name
    }
}
