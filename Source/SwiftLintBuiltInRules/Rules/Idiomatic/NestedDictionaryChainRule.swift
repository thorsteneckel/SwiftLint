import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct NestedDictionaryChainRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "nested_dictionary_chain",
        name: "Nested Dictionary Chain",
        description: "Use an optional chain when a dictionary binding only passes through another lookup or nil",
        rationale: """
            A missing outer dictionary skips the second lookup. When both paths return the same optional type,
            the chain preserves a missing key and a present optional value. The analyzer verifies the two
            standard subscripts, key bindings and resulting optional depth before suggesting a change.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ d: [Int: [Int: Int]]) -> Int? { d[0]?[1] }",
            "func f(_ d: [Int: [Int: Int]]) -> Int? { if let x = d[0] { return x[1] } else { return 0 } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ d: [Int: [Int: Int]]) -> Int? { ↓if let x = d[0] { return x[1] } else { return nil } }",
            "func f(_ d: [Int: [Int: Int?]]) -> Int?? { ↓guard let x = d[0] else { return nil }; return x[1] }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard candidate.matches(types, bytes: bytes, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.start)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Use `\(candidate.chain)` for the nested lookup")
        }
    }
}

private extension NestedDictionaryChainRule {
    struct Access {
        let subscriptCall: SubscriptCallExprSyntax
        let base: DeclReferenceExprSyntax
        let key: ExprSyntax

        init?(_ expr: ExprSyntax?) {
            guard let call = expr?.as(SubscriptCallExprSyntax.self),
                  let base = call.calledExpression.as(DeclReferenceExprSyntax.self),
                  let arg = call.arguments.onlyElement, arg.label == nil else { return nil }
            let key = arg.expression
            guard key.is(DeclReferenceExprSyntax.self) || key.is(IntegerLiteralExprSyntax.self) ||
                key.as(StringLiteralExprSyntax.self)?.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }) == true
            else { return nil }
            subscriptCall = call
            self.base = base
            self.key = key
        }
    }

    struct Candidate {
        let start: AbsolutePosition
        let end: AbsolutePosition
        let pattern: TokenSyntax
        let outer: Access
        let inner: Access
        let failure: NilLiteralExprSyntax
        let returns: Bool

        var chain: String { "\(outer.subscriptCall.trimmedDescription)?[\(inner.key.trimmedDescription)]" }

        init?(
            start: AbsolutePosition,
            end: AbsolutePosition,
            conditions: ConditionElementListSyntax,
            success: CodeBlockItemSyntax.Item?,
            failure: CodeBlockItemSyntax.Item?
        ) {
            guard let binding = conditions.onlyElement?.condition.as(OptionalBindingConditionSyntax.self),
                  binding.bindingSpecifier.tokenKind == .keyword(.let), binding.typeAnnotation == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let outer = Access(binding.initializer?.value), let success, let failure,
                  success.is(ReturnStmtSyntax.self) == failure.is(ReturnStmtSyntax.self),
                  let inner = Access(success.as(ReturnStmtSyntax.self)?.expression ?? success.as(ExprSyntax.self)),
                  let empty = (failure.as(ReturnStmtSyntax.self)?.expression ?? failure.as(ExprSyntax.self))?
                      .as(NilLiteralExprSyntax.self) else { return nil }
            self.start = start
            self.end = end
            pattern = name
            self.outer = outer
            self.inner = inner
            self.failure = empty
            returns = success.is(ReturnStmtSyntax.self)
        }

        func matches(_ types: SourceKitExpressionTypes, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
            guard let nested = types[inner.base], nested.hasPrefix("Swift.Dictionary<"),
                  types[outer.base]?.hasPrefix("Swift.Dictionary<") == true,
                  types[outer.subscriptCall] == "Swift.Optional<\(nested)>",
                  let result = types[inner.subscriptCall], result.hasPrefix("Swift.Optional<"),
                  types[failure] == result,
                  let binding = symbol(inner.base.positionAfterSkippingLeadingTrivia, in: path, arguments: arguments),
                  binding.kind == "source.lang.swift.ref.var.local",
                  path.matchesSourceKitFilePath(binding.value["key.filepath"] as? String),
                  binding.value["key.offset"] as? Int64 == Int64(pattern.positionAfterSkippingLeadingTrivia.utf8Offset),
                  [outer, inner].allSatisfy({ lookup in
                      lookup.subscriptCall.leftSquare.refersToStandardLibrarySymbol(
                          named: "subscript(_:)", in: path, compilerArguments: arguments
                      )
                  }), end.utf8Offset <= bytes.count else { return false }
            let prefix = returns ? "return " : ""
            var preview = bytes
            preview.replaceSubrange(start.utf8Offset..<end.utf8Offset, with: (prefix + chain).utf8)
            guard let source = String(bytes: preview, encoding: .utf8) else { return false }
            let offset = start.utf8Offset + prefix.utf8.count
            let outerStart = outer.subscriptCall.positionAfterSkippingLeadingTrivia.utf8Offset
            let innerBracket = offset + outer.subscriptCall.trimmedDescription.utf8.count + 1
            let keys = [
                (outer.key, offset + outer.key.positionAfterSkippingLeadingTrivia.utf8Offset - outerStart),
                (inner.key, innerBracket + 1),
            ]
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { url, args in
                let revised = SourceKitExpressionTypes(file: url, compilerArguments: args)
                let bracket = outer.subscriptCall.leftSquare.positionAfterSkippingLeadingTrivia.utf8Offset
                let outerBracket = offset + bracket - outerStart
                guard revised[offset..<offset + chain.utf8.count] == result,
                      [outerBracket, innerBracket].allSatisfy({ index in
                          TokenSyntax.leftSquareToken(leadingTrivia: .spaces(index)).refersToStandardLibrarySymbol(
                              named: "subscript(_:)", in: url, compilerArguments: args
                          )
                      }) else { return false }
                return keys.allSatisfy { key, position in
                    guard let keyType = types[key],
                          revised[position..<position + key.trimmedDescription.utf8.count] == keyType
                    else { return false }
                    guard key.is(DeclReferenceExprSyntax.self) else { return true }
                    let keyPosition = key.positionAfterSkippingLeadingTrivia
                    guard let original = symbol(keyPosition, in: path, arguments: arguments)?.symbolIdentifier
                    else { return false }
                    return symbol(
                        AbsolutePosition(utf8Offset: position), in: url, arguments: args
                    )?.symbolIdentifier == original
                }
            }
        }

        private func symbol(
            _ position: AbsolutePosition, in path: URL, arguments: [String]
        ) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: arguments
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: IfExprSyntax) {
            guard let tail = node.elseBody?.as(CodeBlockSyntax.self), !hasComments(node),
                  let candidate = Candidate(start: node.positionAfterSkippingLeadingTrivia,
                                            end: node.endPositionBeforeTrailingTrivia, conditions: node.conditions,
                                            success: node.body.statements.onlyElement?.item,
                                            failure: tail.statements.onlyElement?.item),
                  candidate.returns || isPlainFunctionResult(node) else { return }
            candidates.append(candidate)
        }

        override func visitPost(_ list: CodeBlockItemListSyntax) {
            for (item, next) in zip(list, list.dropFirst()) {
                guard let node = item.item.as(GuardStmtSyntax.self), next.item.is(ReturnStmtSyntax.self),
                      !hasComments(item), !hasComments(next),
                      let candidate = Candidate(start: node.positionAfterSkippingLeadingTrivia,
                                                end: next.item.endPositionBeforeTrailingTrivia,
                                                conditions: node.conditions, success: next.item,
                                                failure: node.body.statements.onlyElement?.item)
                else { continue }
                candidates.append(candidate)
            }
        }

        private func isPlainFunctionResult(_ node: IfExprSyntax) -> Bool {
            guard let item = node.parent?.as(ExpressionStmtSyntax.self)?.parent?.as(CodeBlockItemSyntax.self),
                  let list = item.parent?.as(CodeBlockItemListSyntax.self), list.onlyElement?.id == item.id,
                  let function = list.parent?.as(CodeBlockSyntax.self)?.parent?.as(FunctionDeclSyntax.self)
            else { return false }
            return function.attributes.isEmpty && function.parent?.parent?.parent?.is(SourceFileSyntax.self) == true
        }

        private func hasComments(_ node: some SyntaxProtocol) -> Bool {
            node.tokens(viewMode: .sourceAccurate).contains {
                $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
            }
        }
    }
}
