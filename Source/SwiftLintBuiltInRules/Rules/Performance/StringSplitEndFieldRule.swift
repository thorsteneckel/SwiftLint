import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct StringSplitEndFieldRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "string_split_end_field",
        name: "String Split End Field",
        description: "Avoid materializing every field of a string split to read only its first or last field",
        rationale: """
            For a Character separator, limiting a standard split to one split preserves its first field,
            including the empty-field policy. The last field can be found by scanning backward through the
            original String or Substring. Evaluate the original input and separator once. If empty fields are
            omitted, find the last nonseparator first and return nil when none exists. Otherwise keep the
            original end index, even for an empty input or a trailing separator. Slice from just after the
            preceding separator, or from the original start when there is none.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func f(_ s: String) -> [Substring] { s.split(separator: \",\") }",
            "func f(_ s: String) -> Substring? { s.split(separator: \",\", maxSplits: 1).first }",
        ]),
        triggeringExamples: #examples([
            "func f(_ s: String) -> Substring? { s.split(separator: \",\").↓first }",
            "func f(_ s: Substring, _ c: Character) -> Substring? { s.split(separator: c).↓last }",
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
            guard let inputType = types[candidate.input], ["Swift.String", "Swift.Substring"].contains(inputType),
                  types[candidate.separator] == "Swift.Character",
                  types[candidate.split] == "Swift.Array<Swift.Substring>",
                  types[candidate.member] == "Swift.Optional<Swift.Substring>",
                  candidate.method.refersToStandardLibrarySymbol(named: Self.splitName, in: path,
                                                                 compilerArguments: compilerArguments),
                  candidate.field.refersToStandardLibrarySymbol(named: candidate.field.text, in: path,
                                                                compilerArguments: compilerArguments),
                  let reason = candidate.reason(contents: bytes, inputType: inputType, path: path,
                                                arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.field.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private static let splitName = "split(separator:maxSplits:omittingEmptySubsequences:)"
}

private extension StringSplitEndFieldRule {
    struct Candidate {
        let member: MemberAccessExprSyntax
        let split: FunctionCallExprSyntax
        let input: ExprSyntax
        let separator: ExprSyntax
        let method: TokenSyntax
        let omitEmpty: Bool

        var field: TokenSyntax { member.declName.baseName }

        init?(_ member: MemberAccessExprSyntax) {
            guard ["first", "last"].contains(member.declName.baseName.text), !member.hasError,
                  let call = member.base?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let method = call.calledExpression.as(MemberAccessExprSyntax.self),
                  method.declName.baseName.text == "split", let input = method.base,
                  let first = call.arguments.first, first.label?.text == "separator" else { return nil }
            if call.arguments.count == 1 {
                omitEmpty = true
            } else if call.arguments.count == 2, let last = call.arguments.last,
                      last.label?.text == "omittingEmptySubsequences",
                      let literal = last.expression.as(BooleanLiteralExprSyntax.self) {
                omitEmpty = literal.literal.tokenKind == .keyword(.true)
            } else {
                return nil
            }
            self.member = member
            split = call
            self.input = input
            separator = first.expression
            self.method = method.declName.baseName
        }

        func reason(contents: [UInt8], inputType: String, path: URL, arguments: [String]) -> String? {
            guard field.text == "first" else {
                return omitEmpty
                    ? "Scan backward for the final nonempty field, returning nil if every character is a separator"
                    : "Find the last separator, keeping an empty field for empty input or a trailing separator"
            }
            let insertion = ", maxSplits: 1"
            let index = separator.endPositionBeforeTrailingTrivia.utf8Offset
            guard index <= contents.count else { return nil }
            var bytes = contents
            bytes.insert(contentsOf: insertion.utf8, at: index)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return nil }
            let start = member.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = member.endPositionBeforeTrailingTrivia.utf8Offset + insertion.utf8.count
            let fieldOffset = field.positionAfterSkippingLeadingTrivia.utf8Offset + insertion.utf8.count
            let first = Parser.parse(source: source).token(at: AbsolutePosition(utf8Offset: fieldOffset))
            let verified = SourceKitEditorPreview.verify(
                source, replacing: path, compilerArguments: arguments
            ) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return types[input] == inputType && types[separator] == "Swift.Character" &&
                    types[start..<end] == "Swift.Optional<Swift.Substring>" &&
                    method.refersToStandardLibrarySymbol(named: StringSplitEndFieldRule.splitName, in: file,
                                                         compilerArguments: args) &&
                    first?.refersToStandardLibrarySymbol(named: "first", in: file, compilerArguments: args) == true
            }
            return verified ? "Pass maxSplits: 1 to read the first field with the same empty-field policy" : nil
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: MemberAccessExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
