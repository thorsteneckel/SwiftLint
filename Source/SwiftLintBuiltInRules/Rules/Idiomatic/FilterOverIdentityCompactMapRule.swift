import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FilterOverIdentityCompactMapRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "filter_over_identity_compact_map",
        name: "Filter Over Identity Compact Map",
        description: "Use filter when a compactMap predicate keeps the original element or returns nil",
        rationale: """
            On an array, filter preserves order and visits each element once. The analyzer checks that the
            retained value is the closure parameter, the predicate uses standard scalar operations and the
            replacement keeps the same array type. Optional elements can be unwrapped or discarded by
            compactMap, so they require separate consideration.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int?]) -> [Int] { a.compactMap { $0 } }",
            "func f(_ a: [Int]) -> [Int] { a.compactMap { $0 > 0 ? $0 + 1 : nil } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: [Int]) -> [Int] { a.↓compactMap { $0 > 0 ? $0 : nil } }",
            "func f(_ a: [String]) -> [String] { a.↓compactMap { s in s.isEmpty ? s : nil } }",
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
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let element = types[candidate.expression.thenExpression], Self.scalars.contains(element),
                  types[candidate.receiver] == "Swift.Array<\(element)>",
                  types[candidate.call] == types[candidate.receiver],
                  types[candidate.expression.condition] == "Swift.Bool",
                  candidate.method.refersToStandardLibrarySymbol(named: "compactMap(_:)", in: path,
                                                                 compilerArguments: compilerArguments),
                  candidate.predicate.usesStandardSymbols(in: path, arguments: compilerArguments),
                  candidate.verifiesReplacement(element: element, contents: bytes, path: path,
                                                arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static let scalars = Set([
        "Bool",
        "String",
        "Character",
        "Float",
        "Double",
        "Int",
        "UInt",
        "Int8",
        "Int16",
        "Int32",
        "Int64",
        "Int128",
        "UInt8",
        "UInt16",
        "UInt32",
        "UInt64",
        "UInt128",
    ].map { "Swift.\($0)" })
}

private extension FilterOverIdentityCompactMapRule {
    struct Predicate {
        let symbol: TokenSyntax?
        let symbolName: String

        init?(_ condition: ExprSyntax, parameter: String) {
            func matches(_ expression: ExprSyntax?) -> Bool {
                expression?.as(DeclReferenceExprSyntax.self)?.baseName.text.utf8.elementsEqual(parameter.utf8) == true
            }
            if matches(condition) {
                symbol = nil
                symbolName = ""
            } else if let member = condition.as(MemberAccessExprSyntax.self), matches(member.base),
                      ["isEmpty", "isFinite", "isNaN", "isZero"].contains(member.declName.baseName.text) {
                symbol = member.declName.baseName
                symbolName = member.declName.baseName.text
            } else if let infix = condition.as(InfixOperatorExprSyntax.self),
                      let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                      ["<", ">", "==", "!=", "<=", ">="].contains(operation.text) {
                let literal: ExprSyntax
                if matches(infix.leftOperand) {
                    literal = infix.rightOperand
                } else if matches(infix.rightOperand) {
                    literal = infix.leftOperand
                } else {
                    return nil
                }
                guard literal.is(IntegerLiteralExprSyntax.self) || literal.is(FloatLiteralExprSyntax.self) ||
                    literal.is(BooleanLiteralExprSyntax.self) ||
                    literal.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil else { return nil }
                symbol = operation
                symbolName = operation.text + "(_:_:)"
            } else {
                return nil
            }
        }

        func usesStandardSymbols(in path: URL, arguments: [String]) -> Bool {
            symbol?.refersToStandardLibrarySymbol(named: symbolName, in: path, compilerArguments: arguments) ?? true
        }
    }

    struct Candidate {
        let call: FunctionCallExprSyntax
        let method: TokenSyntax
        let receiver: ExprSyntax
        let expression: TernaryExprSyntax
        let predicate: Predicate

        init?(_ call: FunctionCallExprSyntax) {
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "compactMap", let receiver = member.base,
                  receiver.is(DeclReferenceExprSyntax.self), call.arguments.isEmpty,
                  let closure = call.trailingClosure, call.additionalTrailingClosures.isEmpty,
                  let item = closure.statements.onlyElement, let expression = item.item.as(TernaryExprSyntax.self),
                  expression.elseExpression.is(NilLiteralExprSyntax.self),
                  let kept = expression.thenExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                  !closure.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
                  }) else { return nil }
            let parameter: String
            if let signature = closure.signature {
                guard signature.attributes.isEmpty, signature.capture == nil, signature.effectSpecifiers == nil,
                      signature.returnClause == nil,
                      let only = signature.parameterClause?.as(ClosureShorthandParameterListSyntax.self)?.onlyElement
                else { return nil }
                parameter = only.name.text
            } else {
                parameter = "$0"
            }
            guard kept.text.utf8.elementsEqual(parameter.utf8),
                  let predicate = Predicate(expression.condition, parameter: parameter) else { return nil }
            self.call = call
            method = member.declName.baseName
            self.receiver = receiver
            self.expression = expression
            self.predicate = predicate
        }

        func verifiesReplacement(element: String, contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            let conditionEnd = expression.condition.endPositionBeforeTrailingTrivia.utf8Offset
            let removed = conditionEnd..<expression.endPositionBeforeTrailingTrivia.utf8Offset
            let start = method.positionAfterSkippingLeadingTrivia.utf8Offset
            let name = start..<method.endPositionBeforeTrailingTrivia.utf8Offset
            guard removed.upperBound <= contents.count, let original = receiverIdentity(in: path, arguments: arguments)
            else { return false }
            var bytes = contents
            bytes.removeSubrange(removed)
            bytes.replaceSubrange(name, with: "filter".utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let tree = Parser.parse(source: source)
            func token(at offset: Int) -> TokenSyntax? { tree.token(at: AbsolutePosition(utf8Offset: offset)) }
            let shift = name.count - "filter".utf8.count
            let callEnd = call.endPositionBeforeTrailingTrivia.utf8Offset - removed.count - shift
            let predicateSymbol = predicate.symbol.flatMap {
                token(at: $0.positionAfterSkippingLeadingTrivia.utf8Offset - shift)
            }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard types[receiver] == "Swift.Array<\(element)>",
                      types[call.positionAfterSkippingLeadingTrivia.utf8Offset..<callEnd] == types[receiver],
                      receiverIdentity(in: file, arguments: args) == original,
                      token(at: start)?.refersToStandardLibrarySymbol(
                          named: "filter(_:)", in: file, compilerArguments: args
                      ) == true else { return false }
                guard predicate.symbol != nil else { return true }
                return predicateSymbol?.refersToStandardLibrarySymbol(
                    named: predicate.symbolName, in: file, compilerArguments: args
                ) == true
            }
        }

        private func receiverIdentity(in path: URL, arguments: [String]) -> String? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(receiver.positionAfterSkippingLeadingTrivia),
                arguments: arguments
            )
            return (try? request.sendIfNotDisabled())?["key.usr"] as? String
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
