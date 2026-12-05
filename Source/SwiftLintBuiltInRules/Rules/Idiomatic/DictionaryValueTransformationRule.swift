import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DictionaryValueTransformationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "dictionary_value_transformation",
        name: "Dictionary Value Transformation",
        description: "Use mapValues to transform values while retaining every dictionary key",
        rationale: """
            A dictionary built from transformed entries can retain its original keys directly. The analyzer
            verifies a standard integer operation or string case conversion and the resulting dictionary type.
            It checks key lookups on the result because rebuilding a dictionary can change its iteration order.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func f(_ d: [Int: Int]) -> [Int: Int] {
                Dictionary(uniqueKeysWithValues: d.map { ($0.key, $0.value * 2) })
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func f(_ d: [Int: Int]) -> Int? {
                ↓Dictionary(uniqueKeysWithValues: d.map { ($0.key, $0.value * 2) })[1]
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let key = types[candidate.key], Self.keys.contains(key),
                  let value = types[candidate.transform.input], candidate.transform.supports(type: value),
                  let result = types[candidate.call], types[candidate.base] == "Swift.Dictionary<\(key), \(value)>",
                  result == types[candidate.base], candidate.isStandard(path: path, args: compilerArguments),
                  candidate.usedOnlyForLookup(reads: visitor.reads, path: path, args: compilerArguments),
                  candidate.verifies(result: result, bytes: bytes, path: path, args: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static let integers = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
    private static let keys = integers.union(["Swift.String", "Swift.Character", "Swift.Bool"])
}

private extension DictionaryValueTransformationRule {
    struct Transform {
        let input: ExprSyntax
        let token: TokenSyntax
        let name: String
        let replacement: String
        let stringMethod: Bool

        init?(_ expression: ExprSyntax) {
            if let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
               call.trailingClosure == nil,
               let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
               ["uppercased", "lowercased"].contains(member.declName.baseName.text) {
                token = member.declName.baseName
                input = base
                name = token.text + "()"
                replacement = "$0." + name
                stringMethod = true
            } else if let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3,
                      let first = sequence.elements.first, let last = sequence.elements.last,
                      last.is(IntegerLiteralExprSyntax.self),
                      let operation = sequence.elements.dropFirst().first?.as(BinaryOperatorExprSyntax.self)?.operator,
                      ["+", "-", "*", "&+", "&-", "&*", "|", "^", "&"].contains(operation.text) {
                token = operation
                input = first
                name = token.text + "(_:_:)"
                replacement = "$0 " + token.text + " " + last.trimmedDescription
                stringMethod = false
            } else {
                return nil
            }
        }

        func supports(type: String) -> Bool {
            stringMethod ? type == "Swift.String" : integers.contains(type)
        }
    }

    struct Candidate {
        let call: FunctionCallExprSyntax
        let constructor: TokenSyntax
        let base: DeclReferenceExprSyntax
        let map: TokenSyntax
        let key: ExprSyntax
        let transform: Transform

        init?(_ call: FunctionCallExprSyntax) {
            guard !call.hasError, call.trailingClosure == nil, let arg = call.arguments.onlyElement,
                  arg.label?.text == "uniqueKeysWithValues", let nominal = Self.dictionary(call.calledExpression),
                  let mapped = arg.expression.as(FunctionCallExprSyntax.self), mapped.arguments.isEmpty,
                  let closure = mapped.trailingClosure, closure.signature?.capture == nil,
                  closure.signature?.attributes.isEmpty != false, let item = closure.statements.onlyElement?.item,
                  let expression = item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression,
                  let pair = expression.as(TupleExprSyntax.self),
                  pair.elements.count == 2, let key = pair.elements.first?.expression,
                  let value = pair.elements.last?.expression, let transform = Transform(value),
                  Self.retainsEntry(closure, key: key, value: transform.input),
                  let member = mapped.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "map",
                  let base = member.base?.as(DeclReferenceExprSyntax.self),
                  call.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            self.call = call
            constructor = nominal
            self.base = base
            map = member.declName.baseName
            self.key = key
            self.transform = transform
        }

        private static func dictionary(_ expression: ExprSyntax) -> TokenSyntax? {
            let nominal = expression.as(GenericSpecializationExprSyntax.self)?.expression ?? expression
            if let name = nominal.as(DeclReferenceExprSyntax.self)?.baseName, name.text == "Dictionary" {
                return name
            }
            guard let member = nominal.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "Dictionary",
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" else { return nil }
            return member.declName.baseName
        }

        private static func retainsEntry(_ closure: ClosureExprSyntax, key: ExprSyntax, value: ExprSyntax) -> Bool {
            let names: [String]
            if let clause = closure.signature?.parameterClause {
                guard let list = clause.as(ClosureShorthandParameterListSyntax.self) else { return false }
                names = list.map(\.name.text)
            } else {
                names = ["$0"]
            }
            if names.count == 2 {
                return key.as(DeclReferenceExprSyntax.self)?.baseName.text == names[0] &&
                    value.as(DeclReferenceExprSyntax.self)?.baseName.text == names[1]
            }
            guard let name = names.onlyElement else { return false }
            func field(_ expr: ExprSyntax, named field: String) -> Bool {
                guard let access = expr.as(MemberAccessExprSyntax.self), access.declName.baseName.text == field
                else { return false }
                return access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == name
            }
            return field(key, named: "key") && field(value, named: "value")
        }

        private func symbol(_ offset: Int, path: URL, args: [String]) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(offset), arguments: args
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }

        func isStandard(path: URL, args: [String]) -> Bool {
            let location = constructor.positionAfterSkippingLeadingTrivia.utf8Offset
            guard let type = symbol(location, path: path, args: args), type.symbolIdentifier == "s:SD",
                  type.secondarySymbols.contains(where: {
                      $0.symbolIdentifier == "s:SD20uniqueKeysWithValuesSDyxq_Gqd__n_tcSTRd__x_q_t7ElementRtd__lufc"
                  }) else { return false }
            return map.refersToStandardLibrarySymbol(named: "map(_:)", in: path, compilerArguments: args) &&
                transform.token.refersToStandardLibrarySymbol(named: transform.name, in: path, compilerArguments: args)
        }

        func usedOnlyForLookup(reads: [String: [DeclReferenceExprSyntax]], path: URL, args: [String]) -> Bool {
            func lookup(_ expression: ExprSyntax) -> Bool {
                guard let subscriptCall = expression.parent?.as(SubscriptCallExprSyntax.self),
                      subscriptCall.calledExpression.id == expression.id else { return false }
                return symbol(subscriptCall.leftSquare.positionAfterSkippingLeadingTrivia.utf8Offset,
                              path: path, args: args)?.symbolIdentifier == "s:SDyq_Sgxcip"
            }
            if lookup(ExprSyntax(call)) {
                return true
            }
            guard let binding = call.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                  let token = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let declared = symbol(token.positionAfterSkippingLeadingTrivia.utf8Offset, path: path, args: args),
                  declared.kind == "source.lang.swift.decl.var.local", let usr = declared.symbolIdentifier,
                  let uses = reads[token.text] else { return false }
            var consumed = false
            for use in uses {
                let offset = use.baseName.positionAfterSkippingLeadingTrivia.utf8Offset
                guard let selected = symbol(offset, path: path, args: args)?.symbolIdentifier else { return false }
                if selected == usr {
                    guard lookup(ExprSyntax(use)) else { return false }
                    consumed = true
                }
            }
            return consumed
        }

        func verifies(result: String, bytes: [UInt8], path: URL, args: [String]) -> Bool {
            let basePosition = base.positionAfterSkippingLeadingTrivia.utf8Offset
            let opPosition = transform.token.positionAfterSkippingLeadingTrivia.utf8Offset
            guard let inputUSR = symbol(basePosition, path: path, args: args)?.symbolIdentifier,
                  let operation = symbol(opPosition, path: path, args: args)?.symbolIdentifier else { return false }
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let extent = start..<call.endPositionBeforeTrailingTrivia.utf8Offset
            guard extent.upperBound <= bytes.count else { return false }
            let method = start + base.trimmedDescription.utf8.count + 1
            let prefix = base.trimmedDescription + ".mapValues { "
            let replacement = prefix + transform.replacement + " }"
            let separator = transform.stringMethod ? "$0." : "$0 "
            let offset = start + prefix.utf8.count + separator.utf8.count
            var changed = bytes
            changed.replaceSubrange(extent, with: replacement.utf8)
            guard let source = String(bytes: changed, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard let chosen = symbol(method, path: file, args: args), chosen.moduleName == "Swift",
                      chosen.name == "mapValues(_:)", chosen.value["key.is_system"]?.isEqualTo(true) == true
                else { return false }
                return types[start..<(start + replacement.utf8.count)] == result &&
                    symbol(start, path: file, args: args)?.symbolIdentifier == inputUSR &&
                    symbol(offset, path: file, args: args)?.symbolIdentifier == operation
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()
        var reads = [String: [DeclReferenceExprSyntax]]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            reads[node.baseName.text, default: []].append(node)
        }
    }
}
