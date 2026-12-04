import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DictionaryPairConstructionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "dictionary_pair_construction",
        name: "Dictionary Pair Construction",
        description: "Construct the dictionary directly from these pairs with the same duplicate-key policy",
        rationale: """
            A reduction that only stores each pair's value at its key can use a dictionary initializer.
            Use uniqueKeysWithValues only when the keys are proven distinct. Subscript assignment keeps the last
            value for a duplicate key, which can be expressed with uniquingKeysWith. Check the original and proposed
            operations and restrict the result to ordinary dictionary lookup so iteration order is unobservable.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func f(_ pairs: [(Int, Int)], _ key: Int) -> Int? {
                pairs.reduce(into: [:]) { $0[$1.0, default: 0] += $1.1 }[key]
            }
            """,
            """
            func f(_ pairs: [(Int, Int)]) -> [Int: Int] {
                pairs.reduce(into: [:]) { $0[$1.0] = $1.1 }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func f(_ pairs: [(Int, Int)], _ key: Int) -> Int? {
                pairs.↓reduce(into: [:]) { $0[$1.0] = $1.1 }[key]
            }
            """,
            """
            func f(_ key: Int) -> Int? {
                [(1, 5), (2, 9)].↓reduce(into: [:]) { table, pair in table[pair.0] = pair.1 }[key]
            }
            """,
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        let emptyInitializers = visitor.candidates.contains { $0.emptyInitializer != nil } ?
            file.standardEmptyInitializers(path: path, arguments: compilerArguments) : []
        return visitor.candidates.compactMap { candidate in
            guard candidate.emptyInitializer.map({ emptyInitializers.contains($0) }) != false,
                  let reason = candidate.reason(types: types, bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.reduce.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [PairReduction]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let candidate = PairReduction(node) { candidates.append(candidate) }
        }
    }
}

private struct PairReduction {
    let call: FunctionCallExprSyntax
    let reduce: TokenSyntax
    let source: ExprSyntax
    let key: MemberAccessExprSyntax
    let value: MemberAccessExprSyntax
    let write: SubscriptCallExprSyntax
    let lookup: SubscriptCallExprSyntax
    let emptyInitializer: ByteCount?

    init?(_ call: FunctionCallExprSyntax) {
        guard let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "reduce",
              let source = method.base, let initial = call.arguments.onlyElement, initial.label?.text == "into",
              let closure = call.trailingClosure, closure.signature?.capture == nil,
              closure.signature?.attributes.isEmpty != false, call.additionalTrailingClosures.isEmpty,
              let assignment = closure.statements.onlyElement?.item.as(InfixOperatorExprSyntax.self),
              assignment.operator.is(AssignmentExprSyntax.self),
              let write = assignment.leftOperand.as(SubscriptCallExprSyntax.self),
              let result = write.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text,
              let index = write.arguments.onlyElement, index.label == nil,
              let key = index.expression.as(MemberAccessExprSyntax.self), key.declName.baseName.text == "0",
              let value = assignment.rightOperand.as(MemberAccessExprSyntax.self), value.declName.baseName.text == "1",
              let pair = key.base?.as(DeclReferenceExprSyntax.self)?.baseName.text,
              value.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == pair,
              closure.hasParameters(result: result, pair: pair), let lookup = call.onlyLookup else { return nil }
        if let literal = initial.expression.as(DictionaryExprSyntax.self), case .colon = literal.content {
            emptyInitializer = nil
        } else if let constructor = initial.expression.as(FunctionCallExprSyntax.self), constructor.arguments.isEmpty,
                  constructor.trailingClosure == nil, let token = constructor.dictionaryTypeToken {
            emptyInitializer = ByteCount(token.positionAfterSkippingLeadingTrivia.utf8Offset)
        } else {
            return nil
        }
        self.call = call
        reduce = method.declName.baseName
        self.source = source
        self.key = key
        self.value = value
        self.write = write
        self.lookup = lookup
    }

    func reason(types: SourceKitExpressionTypes, bytes: [UInt8], path: URL, arguments: [String]) -> String? {
        guard let keyType = types[key], Self.integers.contains(keyType),
              let valueType = types[value], Self.scalars.contains(valueType),
              types[source] == "Swift.Array<(\(keyType), \(valueType))>",
              let result = types[call], result == "Swift.Dictionary<\(keyType), \(valueType)>",
              reduce.refersToStandardLibrarySymbol(named: "reduce(into:_:)", in: path, compilerArguments: arguments),
              [write, lookup].allSatisfy({ $0.isStandardLookup(path: path, arguments: arguments) })
        else { return nil }
        let unique: Bool
        if let literal = source.as(ArrayExprSyntax.self), let keys = literal.integerPairKeys {
            unique = keys.count == Set(keys).count
        } else if let input = source.as(DeclReferenceExprSyntax.self),
                  input.baseName.symbol(path: path, arguments: arguments)?.kind == "source.lang.swift.ref.var.local" {
            unique = false
        } else {
            return nil
        }
        let input = source.trimmedDescription
        let prefix = "Swift.Dictionary."
        let initializer = unique ? "init(uniqueKeysWithValues:)" : "init(_:uniquingKeysWith:)"
        let replacement = unique ? prefix + "init(uniqueKeysWithValues: " + input + ")" :
            prefix + "init(" + input + ", uniquingKeysWith: { _, next in next })"
        let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = call.endPositionBeforeTrailingTrivia.utf8Offset
        guard end <= bytes.count else { return nil }
        var changed = bytes
        changed.replaceSubrange(start..<end, with: replacement.utf8)
        guard let content = String(bytes: changed, encoding: .utf8),
              path.withTypeCheckedBuffer(contents: content, compilerArguments: arguments, check: { file, args in
                  let offset = ByteCount(start + prefix.utf8.count)
                  let request = Request.cursorInfoWithoutSymbolGraph(
                      file: file.filepath, offset: offset, arguments: args
                  )
                  guard let info = try? request.sendIfNotDisabled(), info["key.name"]?.isEqualTo(initializer) == true,
                        info["key.modulename"]?.isEqualTo("Swift") == true,
                        info["key.is_system"]?.isEqualTo(true) == true
                  else { return false }
                  let resultTypes = SourceKitExpressionTypes(file: file, compilerArguments: args)
                  return resultTypes[start..<(start + replacement.utf8.count)] == result
              }) else { return nil }
        return unique ? "Use Dictionary(uniqueKeysWithValues:) for these distinct keys" :
            "Use Dictionary(_:uniquingKeysWith:) and keep the last value for duplicate keys"
    }

    private static let integers = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
    private static let scalars = integers.union(["Swift.Bool", "Swift.Float", "Swift.Double"])
}

private extension ClosureExprSyntax {
    func hasParameters(result: String, pair: String) -> Bool {
        guard let signature else { return result == "$0" && pair == "$1" }
        guard case let .simpleInput(parameters) = signature.parameterClause else { return false }
        return parameters.map(\.name.text) == [result, pair] && result != pair
    }
}

private extension FunctionCallExprSyntax {
    var dictionaryTypeToken: TokenSyntax? {
        if let dictionary = calledExpression.as(DictionaryExprSyntax.self) { return dictionary.leftSquare }
        let specialized = calledExpression.as(GenericSpecializationExprSyntax.self)
        return specialized?.expression.lastToken(viewMode: .sourceAccurate)
    }

    var onlyLookup: SubscriptCallExprSyntax? {
        if let lookup = parent?.as(SubscriptCallExprSyntax.self), lookup.calledExpression.id == id { return lookup }
        guard let binding = parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.text == "let",
              variable.attributes.isEmpty, variable.modifiers.isEmpty, variable.bindings.count == 1,
              let body = variable.parent?.parent?.as(CodeBlockItemListSyntax.self), body.count == 2,
              body.first?.item.id == variable.id, body.parent?.parent?.is(FunctionDeclSyntax.self) == true,
              let lookup = body.last?.item.as(ReturnStmtSyntax.self)?.expression?.as(SubscriptCallExprSyntax.self),
              lookup.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == name.text,
              lookup.arguments.onlyElement?.expression.is(DeclReferenceExprSyntax.self) == true
        else { return nil }
        return lookup
    }
}

private extension ArrayExprSyntax {
    var integerPairKeys: [UInt64]? {
        var keys = [UInt64]()
        for element in elements {
            guard let pair = element.expression.as(TupleExprSyntax.self), pair.elements.count == 2,
                  let first = pair.elements.first?.expression.as(IntegerLiteralExprSyntax.self),
                  pair.elements.last?.expression.is(IntegerLiteralExprSyntax.self) == true,
                  let key = UInt64(first.literal.text) else { return nil }
            keys.append(key)
        }
        return keys
    }
}

private extension SubscriptCallExprSyntax {
    func isStandardLookup(path: URL, arguments: [String]) -> Bool {
        let symbol = leftSquare.symbol(path: path, arguments: arguments)
        return symbol?.value["key.usr"]?.isEqualTo("s:SDyq_Sgxcip") == true
    }
}

private extension TokenSyntax {
    func symbol(path: URL, arguments: [String]) -> SourceKittenDictionary? {
        let offset = ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset)
        let request = Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}

private extension SwiftLintFile {
    func standardEmptyInitializers(path: URL, arguments: [String]) -> Set<ByteCount> {
        guard let index = try? Request.index(file: path.filepath, arguments: arguments).sendIfNotDisabled()
        else { return [] }
        return Set(SourceKittenDictionary(index).traverseEntitiesDepthFirst { _, entity -> ByteCount? in
            guard entity.kind == "source.lang.swift.ref.function.constructor",
                  entity.value["key.usr"]?.isEqualTo("s:S2Dyxq_Gycfc") == true, let line = entity.line,
                  let column = entity.column else { return nil }
            return stringView.byteOffset(forLine: line, bytePosition: column)
        })
    }
}
