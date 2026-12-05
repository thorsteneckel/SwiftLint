import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ContextualCollectionLiteralRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "contextual_collection_literal",
        name: "Contextual Collection Literal",
        description: "Use an equivalent set or dictionary literal when the binding already provides its type",
        rationale: """
            A typed binding can provide the intended collection type for a direct literal. The analyzer
            checks standard Set sequence and Dictionary unique-key initializers, requires provably distinct
            constant dictionary keys, and checks the new collection and element types. Stable inputs and
            existing conflict resolution must retain their behavior.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f() { let s = Set([1, 2]); print(s) }",
            "func f() { let d: [Int: Int] = Dictionary([(1, 2)], uniquingKeysWith: +); print(d) }",
        ]),
        triggeringExamples: #examples([
            "func f() { let s: Set<Int> = ↓Set([1, 2]); print(s) }",
            #"func f() { let d: [String: Int] = ↓Dictionary(uniqueKeysWithValues: [("a", 1)]); print(d) }"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let result = types[candidate.call], candidate.isStandard(path: path, arguments: compilerArguments),
                  let layout = candidate.layout(types: types, result: result, file: file, arguments: compilerArguments),
                  candidate.verifies(layout, result: result, contents: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }
}

private extension ContextualCollectionLiteralRule {
    struct Layout {
        let source: String
        let inputTypes: [String]
    }

    struct Candidate {
        let call: FunctionCallExprSyntax
        let array: ArrayExprSyntax
        let typeName: TokenSyntax
        let initializer: TokenSyntax

        var isSet: Bool { typeName.text == "Set" }

        func isStandard(path: URL, arguments: [String]) -> Bool {
            func info(_ token: TokenSyntax) -> SourceKittenDictionary? {
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia),
                    arguments: arguments
                )
                return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
            }
            guard let nominal = info(typeName), nominal.symbolIdentifier == (isSet ? "s:Sh" : "s:SD"),
                  let constructor = typeName.id == initializer.id ? nominal : info(initializer) else { return false }
            let usr = isSet ? "s:ShyShyxGqd__nc7ElementQyd__RszSTRd__lufc" :
                "s:SD20uniqueKeysWithValuesSDyxq_Gqd__n_tcSTRd__x_q_t7ElementRtd__lufc"
            return ([constructor] + constructor.secondarySymbols).contains { $0.symbolIdentifier == usr }
        }

        func layout(
            types: SourceKitExpressionTypes, result: String, file: SwiftLintFile, arguments: [String]
        ) -> Layout? {
            let elements = array.elements.map(\.expression)
            if isSet {
                guard result.hasPrefix("Swift.Set<") else { return nil }
                var texts = Set<String>()
                for element in elements {
                    guard let type = types[element], result == "Swift.Set<\(type)>",
                          Self.stable(element, type: type, file: file, arguments: arguments) else { return nil }
                    if type == "Swift.String" || type == "Swift.Character" {
                        guard let key = Self.key(element, type: type), texts.insert(key).inserted else { return nil }
                    } else if !Self.integerTypes.contains(type), type != "Swift.Bool" {
                        return nil
                    }
                }
                return Layout(source: array.trimmedDescription, inputTypes: elements.compactMap { types[$0] })
            }
            guard result.hasPrefix("Swift.Dictionary<") else { return nil }
            var keys = Set<String>()
            var pairs = [String]()
            var inputTypes = [String]()
            for element in elements {
                guard let tuple = element.as(TupleExprSyntax.self), tuple.elements.count == 2,
                      let key = tuple.elements.first, let value = tuple.elements.last,
                      key.label == nil, value.label == nil,
                      let keyType = types[key.expression], let valueType = types[value.expression],
                      result == "Swift.Dictionary<\(keyType), \(valueType)>",
                      let identity = Self.key(key.expression, type: keyType), keys.insert(identity).inserted,
                      Self.stable(value.expression, type: valueType, file: file, arguments: arguments)
                else { return nil }
                pairs.append(key.expression.trimmedDescription + ": " + value.expression.trimmedDescription)
                inputTypes.append(contentsOf: [keyType, valueType])
            }
            let source = pairs.isEmpty ? "[:]" : "[" + pairs.joined(separator: ", ") + "]"
            return Layout(source: source, inputTypes: inputTypes)
        }

        private static let integerTypes = Set(["Int", "UInt"].flatMap { prefix in
            ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
        })

        private static func key(_ expression: ExprSyntax, type: String) -> String? {
            if type == "Swift.String" || type == "Swift.Character" {
                return expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            }
            if type == "Swift.Bool" {
                return expression.as(BooleanLiteralExprSyntax.self)?.literal.text
            }
            guard integerTypes.contains(type), let token = expression.as(IntegerLiteralExprSyntax.self)?.literal
            else { return nil }
            let text = token.text.replacingOccurrences(of: "_", with: "")
            let (prefix, radix) = [("0b", 2), ("0o", 8), ("0x", 16)].first { text.hasPrefix($0.0) } ?? ("", 10)
            return UInt64(text.dropFirst(prefix.count), radix: radix).map(String.init)
        }

        private static func stable(
            _ value: ExprSyntax, type: String, file: SwiftLintFile, arguments: [String]
        ) -> Bool {
            if let ref = value.as(DeclReferenceExprSyntax.self), let path = file.path {
                return ref.baseName.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments)
            }
            if key(value, type: type) != nil {
                return true
            }
            return ["Swift.Double", "Swift.Float"].contains(type) && value.is(FloatLiteralExprSyntax.self)
        }

        func verifies(_ layout: Layout, result: String, contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            let start = call.positionAfterSkippingLeadingTrivia
            let range = start.utf8Offset..<call.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count else { return false }
            var bytes = contents
            bytes.replaceSubrange(range, with: layout.source.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8),
                  let literal = Parser.parse(source: source).token(at: start)?.parent?.as(ExprSyntax.self)
            else { return false }
            let projected: [ExprSyntax]
            if let array = literal.as(ArrayExprSyntax.self) {
                projected = array.elements.map(\.expression)
            } else if let dictionary = literal.as(DictionaryExprSyntax.self),
                      case let .elements(entries) = dictionary.content {
                projected = entries.flatMap { [$0.key, $0.value] }
            } else if literal.is(DictionaryExprSyntax.self), layout.inputTypes.isEmpty {
                projected = []
            } else {
                return false
            }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return types[literal] == result && projected.map { types[$0] } == layout.inputTypes.map(Optional.some)
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.trailingClosure == nil, let argument = node.arguments.onlyElement,
                  let array = argument.expression.as(ArrayExprSyntax.self),
                  let binding = node.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                  binding.typeAnnotation != nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
                  variable.attributes.isEmpty, let names = Self.names(node.calledExpression),
                  argument.label?.text == (names.type.text == "Set" ? nil : "uniqueKeysWithValues"),
                  node.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return }
            candidates.append(Candidate(call: node, array: array, typeName: names.type, initializer: names.initializer))
        }

        private static func names(_ expression: ExprSyntax) -> (type: TokenSyntax, initializer: TokenSyntax)? {
            let explicit = expression.as(MemberAccessExprSyntax.self).flatMap {
                $0.declName.baseName.tokenKind == .keyword(.`init`) ? $0 : nil
            }
            let base = explicit?.base ?? expression
            let nominal = base.as(GenericSpecializationExprSyntax.self)?.expression ?? base
            let token: TokenSyntax
            if let direct = nominal.as(DeclReferenceExprSyntax.self) {
                token = direct.baseName
            } else if let member = nominal.as(MemberAccessExprSyntax.self),
                      member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" {
                token = member.declName.baseName
            } else {
                return nil
            }
            guard token.text == "Set" || token.text == "Dictionary" else { return nil }
            return (token, explicit?.declName.baseName ?? token)
        }
    }
}
