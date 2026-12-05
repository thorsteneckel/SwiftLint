import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct EmptyDequeInitializerRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_deque_initializer",
        name: "Empty Deque Initializer",
        description: "Use the empty initializer when an Apple Swift Collections Deque is built from an empty array",
        rationale: """
            For an empty Swift array, the Swift Collections collection initializer creates the same empty
            Deque storage as init(). The analyzer resolves both initializers and confirms that removing the
            literal preserves the element type in the surrounding binding or return.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import DequeModule\nlet queue = Deque<Int>()",
            "import DequeModule\nlet queue = Deque<Int>([1])",
        ]),
        triggeringExamples: #examples([
            "import DequeModule\nlet queue = Deque<Int>(↓[])",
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
        guard visitor.candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let bytes = Array(file.contents.utf8)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard let result = candidate.dequeType(in: types),
                  candidate.selects(.collection, in: path, arguments: compilerArguments),
                  candidate.verifiesEmpty(result: result, bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.literal.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension EmptyDequeInitializerRule {
    enum Constructor: String {
        case collection = "s:11DequeModule0A0VyACyxGqd__c7ElementQyd__RszSlRd__lufc"
        case empty = "s:11DequeModule0A0VACyxGycfc"
    }

    struct Candidate {
        let call: FunctionCallExprSyntax
        let literal: ArrayExprSyntax
        let initializer: TokenSyntax

        func dequeType(in types: SourceKitExpressionTypes) -> String? {
            let prefix = "Swift.Array<"
            guard let input = types[literal], input.hasPrefix(prefix), input.hasSuffix(">"),
                  let result = types[call], result == "DequeModule.Deque<" + input.dropFirst(prefix.count)
            else { return nil }
            return result
        }

        func selects(_ constructor: Constructor, in path: URL, arguments: [String]) -> Bool {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(initializer.positionAfterSkippingLeadingTrivia),
                arguments: arguments
            )
            guard let response = try? request.sendIfNotDisabled() else { return false }
            let reference = SourceKittenDictionary(response)
            return ([reference] + reference.secondarySymbols).contains {
                $0.kind == "source.lang.swift.ref.function.constructor" && $0.symbolIdentifier == constructor.rawValue
            }
        }

        func verifiesEmpty(result: String, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
            let start = literal.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = literal.endPositionBeforeTrailingTrivia.utf8Offset
            var preview = bytes
            preview.removeSubrange(start..<end)
            let callStart = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let callEnd = call.endPositionBeforeTrailingTrivia.utf8Offset - (end - start)
            guard let text = String(bytes: preview, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: text, compilerArguments: arguments) { virtual, inputs in
                selects(.empty, in: virtual, arguments: inputs) &&
                    SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)[callStart..<callEnd] == result
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.trailingClosure == nil, let argument = node.arguments.onlyElement,
                  argument.label == nil, argument.trailingComma == nil,
                  let array = argument.expression.as(ArrayExprSyntax.self), array.elements.isEmpty,
                  let token = Self.constructor(node.calledExpression), let parent = node.parent,
                  parent.is(InitializerClauseSyntax.self) || parent.is(ReturnStmtSyntax.self),
                  array.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return }
            candidates.append(Candidate(call: node, literal: array, initializer: token))
        }

        private static func constructor(_ expression: ExprSyntax) -> TokenSyntax? {
            let explicit = expression.as(MemberAccessExprSyntax.self).flatMap {
                $0.declName.baseName.tokenKind == .keyword(.`init`) ? $0 : nil
            }
            if let explicit, explicit.base == nil {
                return explicit.declName.baseName
            }
            let base = explicit?.base ?? expression
            let nominal = base.as(GenericSpecializationExprSyntax.self)?.expression ?? base
            let token = nominal.as(DeclReferenceExprSyntax.self)?.baseName ??
                nominal.as(MemberAccessExprSyntax.self)?.declName.baseName
            guard let token, token.text == "Deque" else { return nil }
            return explicit?.declName.baseName ?? token
        }
    }
}
