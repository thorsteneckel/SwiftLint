import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RedundantPrintArgumentRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_print_argument",
        name: "Redundant Print Argument",
        description: "Omit a literal separator between fewer than two values or an empty string printed to stdout",
        rationale: """
            Swift's `print` only writes a separator between values. When printing to standard output,
            passing a single empty string also produces the same output as passing no values. Removing
            the empty argument of a call with an explicit output stream could change its individual
            `write` calls. The analyzer resolves the overload again with the argument removed.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            #"func f() { print(1, 2, separator: "-") }"#,
            #"func f(_ s: String) { print(1, separator: s) }"#,
        ]),
        triggeringExamples: #examples([
            #"func f() { print(1, ↓separator: "-") }"#,
            #"func f() { Swift.print(↓"") }"#,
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
        let bytes = Array(file.contents.utf8)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard types[candidate.argument.expression] == "Swift.String",
                  candidate.isStandardPrint(in: path, compilerArguments: compilerArguments),
                  let source = candidate.removingArgument(from: bytes),
                  SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: compilerArguments, check: {
                      candidate.isStandardPrint(in: $0, compilerArguments: $1)
                  }) else { return nil }
            let position = candidate.argument.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension RedundantPrintArgumentRule {
    struct Candidate {
        let function: TokenSyntax
        let overload: String
        let argument: LabeledExprSyntax
        let precedingComma: TokenSyntax?

        func isStandardPrint(in path: URL, compilerArguments: [String]) -> Bool {
            function.refersToStandardLibrarySymbol(named: overload, in: path, compilerArguments: compilerArguments)
        }

        func removingArgument(from contents: [UInt8]) -> String? {
            let first = precedingComma?.positionAfterSkippingLeadingTrivia ??
                argument.positionAfterSkippingLeadingTrivia
            let range = first.utf8Offset..<argument.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count else { return nil }
            var bytes = contents
            // Retain original byte offsets and line breaks while type-checking the remaining arguments.
            for index in range where bytes[index] != 10 && bytes[index] != 13 {
                bytes[index] = 32
            }
            return String(bytes: bytes, encoding: .utf8)
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.trailingClosure == nil,
                  let function = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                      node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  function.text == "print" else { return }
            let arguments = Array(node.arguments)
            let values = arguments.filter { $0.label == nil }
            guard values.count <= 1 else { return }
            let stream = arguments.contains { $0.label?.text == "to" }
            let separator = arguments.first { $0.label?.text == "separator" }
            let argument: LabeledExprSyntax
            if let separator, separator.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil {
                argument = separator
            } else if !stream, let value = values.first,
                      value.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue?.isEmpty == true {
                argument = value
            } else {
                return
            }
            guard let index = arguments.firstIndex(of: argument) else { return }
            let comma = argument.trailingComma == nil && index > 0 ? arguments[index - 1].trailingComma : nil
            let tokens = [comma].compactMap(\.self) + Array(argument.tokens(viewMode: .sourceAccurate))
            guard tokens.allSatisfy({ !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments })
            else { return }
            let overload = stream ? "print(_:separator:terminator:to:)" : "print(_:separator:terminator:)"
            candidates.append(Candidate(function: function, overload: overload, argument: argument,
                                        precedingComma: comma))
        }
    }
}
