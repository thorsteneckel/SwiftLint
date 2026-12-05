import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct EmptyCollectionFactoryRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_collection_factory",
        name: "Empty Collection Factory",
        description: "Use the standard initializer for a factory that only creates an empty array or dictionary",
        rationale: """
            A typed factory can refer to Array.init or Dictionary.init without repeating its generic arguments.
            The analyzer checks the initializer and the full function type in the original compilation context.
            For calls to a local source declaration, it also checks the selected function and excludes result
            builder parameters, which can transform an otherwise empty collection.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "let build: () -> Set<Int> = { [] }",
            "let build: () -> [Int] = { [1] }",
        ]),
        triggeringExamples: #examples([
            "let build: () -> [Int] = ↓{ [] }",
            "func use(_ build: () -> [String: Int]) {}\nfunc f() { use ↓{ [:] } }",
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
            guard candidate.matches(types, bytes: bytes, path: path, arguments: compilerArguments,
                                    labels: visitor.factoryLabels) else { return nil }
            let reason = "Use `\(candidate.constructor).init` for this empty collection factory"
            let location = Location(file: file, position: candidate.closure.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension EmptyCollectionFactoryRule {
    struct Candidate {
        let closure: ClosureExprSyntax
        let literal: ExprSyntax
        let constructor: String
        let call: FunctionCallExprSyntax?

        init?(_ node: ClosureExprSyntax) {
            guard node.signature == nil, let item = node.statements.onlyElement,
                  let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression,
                  !node.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
                  }) else { return nil }
            if expression.as(ArrayExprSyntax.self)?.elements.isEmpty == true {
                constructor = "Array"
            } else if expression.as(DictionaryExprSyntax.self)?.content.is(TokenSyntax.self) == true {
                constructor = "Dictionary"
            } else {
                return nil
            }
            if let binding = node.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
               let variable = binding.parent?.parent?.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
               binding.typeAnnotation?.type.is(FunctionTypeSyntax.self) == true {
                call = nil
            } else if let argument = node.parent?.as(LabeledExprSyntax.self),
                      let outer = argument.parent?.parent?.as(FunctionCallExprSyntax.self),
                      outer.arguments.onlyElement?.id == argument.id, outer.trailingClosure == nil {
                call = outer
            } else if let outer = node.parent?.as(FunctionCallExprSyntax.self), outer.leftParen == nil,
                      outer.trailingClosure?.id == node.id, outer.additionalTrailingClosures.isEmpty {
                call = outer
            } else {
                return nil
            }
            closure = node
            literal = expression
        }

        func matches(
            _ types: SourceKitExpressionTypes, bytes: [UInt8], path: URL, arguments: [String], labels: [Int: String]
        ) -> Bool {
            guard let collection = types[literal], collection.hasPrefix("Swift.\(constructor)<"),
                  let factory = types[closure], factory == "() -> \(collection)" else { return false }
            var start = closure.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = closure.endPositionBeforeTrailingTrivia.utf8Offset
            let reference = "\(constructor).init"
            var prefix = ""
            var suffix = ""
            var symbol: (TokenSyntax, String)?
            if let call {
                guard let callee = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                      let info = symbolInfo(callee.positionAfterSkippingLeadingTrivia, in: path, arguments: arguments),
                      path.matchesSourceKitFilePath(info.value["key.filepath"] as? String),
                      let usr = info.symbolIdentifier,
                      let offset = info.value["key.offset"] as? Int64, let label = labels[Int(offset)]
                else { return false }
                symbol = (callee, usr)
                if call.trailingClosure != nil {
                    guard !callee.trailingTrivia.containsComments else { return false }
                    start = callee.endPositionBeforeTrailingTrivia.utf8Offset
                    prefix = label == "_" ? "(" : "(\(label): "
                    suffix = ")"
                }
            }
            guard start < end, end <= bytes.count else { return false }
            var preview = bytes
            let replacement = prefix + reference + suffix
            preview.replaceSubrange(start..<end, with: replacement.utf8)
            guard let source = String(bytes: preview, encoding: .utf8) else { return false }
            let offset = start + prefix.utf8.count
            let initPosition = AbsolutePosition(utf8Offset: offset + constructor.utf8.count + 1)
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { url, args in
                let revised = SourceKitExpressionTypes(file: url, compilerArguments: args)
                let expected = constructor == "Array" ? "s:S2ayxGycfc" : "s:S2Dyxq_Gycfc"
                guard revised[offset..<offset + reference.utf8.count] == factory,
                      symbolInfo(initPosition, in: url, arguments: args)?.symbolIdentifier == expected else {
                    return false
                }
                guard let call, let (token, original) = symbol else { return true }
                let callStart = call.positionAfterSkippingLeadingTrivia.utf8Offset
                let callEnd = call.endPositionBeforeTrailingTrivia.utf8Offset + replacement.utf8.count - (end - start)
                guard let result = types[call], revised[callStart..<callEnd] == result else { return false }
                let updatedSymbol = symbolInfo(token.positionAfterSkippingLeadingTrivia, in: url, arguments: args)
                return updatedSymbol?.symbolIdentifier == original
            }
        }

        private func symbolInfo(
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
        var factoryLabels = [Int: String]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard node.attributes.isEmpty, let parameter = node.signature.parameterClause.parameters.onlyElement,
                  parameter.attributes.isEmpty, parameter.modifiers.isEmpty,
                  let function = parameter.type.as(FunctionTypeSyntax.self), function.parameters.isEmpty,
                  function.effectSpecifiers == nil else { return }
            factoryLabels[node.name.positionAfterSkippingLeadingTrivia.utf8Offset] = parameter.firstName.text
        }

        override func visitPost(_ node: ClosureExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
