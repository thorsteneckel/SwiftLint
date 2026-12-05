import Foundation
import SwiftLintCore
import SwiftSyntax

struct RedundantSplitDefaultsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_split_defaults",
        name: "Redundant Split Defaults",
        description: "Omit the explicit default limit and empty-subsequence policy in a standard collection split",
        rationale: """
            Array and string collections split without a limit and omit empty subsequences by default. Keep the
            separator and omit the two explicit defaults when the shorter call resolves to the same declaration
            and result type. A deliberate limit, empty-field policy, or comment on the arguments is preserved.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func fields(_ text: String, _ sep: Character) -> [Substring] { text.split(separator: sep) }",
            "let parts = [1, 0].split(separator: 0, maxSplits: Int.max, omittingEmptySubsequences: false)",
        ]),
        triggeringExamples: #examples([
            "let parts = [1, 0].split(separator: 0, ↓maxSplits: Int.max, omittingEmptySubsequences: true)",
            "let b = [true].split(separator: true, ↓maxSplits: Swift.Int.max, omittingEmptySubsequences: true)",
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
        guard visitor.splits.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.splits.compactMap { split in
            guard split.canOmitDefaults(in: path, arguments: compilerArguments, bytes: bytes, types: types)
            else { return nil }
            let location = Location(file: file, position: split.limit.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var splits = [SplitDefaults]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let split = SplitDefaults(node) {
                splits.append(split)
            }
        }
    }
}

private struct SplitDefaults {
    let call: FunctionCallExprSyntax
    let method: TokenSyntax
    let limit: TokenSyntax
    let int: TokenSyntax
    let maximum: TokenSyntax
    let removed: Range<Int>

    init?(_ call: FunctionCallExprSyntax) {
        guard let method = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              method.text == "split", call.trailingClosure == nil, let right = call.rightParen else { return nil }
        let args = Array(call.arguments)
        guard args.map({ $0.label?.text }) == ["separator", "maxSplits", "omittingEmptySubsequences"],
              let comma = args[0].trailingComma, let limit = args[1].label,
              let maxAccess = args[1].expression.as(MemberAccessExprSyntax.self),
              maxAccess.declName.baseName.text == "max", let int = maxAccess.base?.splitIntName,
              args[2].expression.as(BooleanLiteralExprSyntax.self)?.literal.text == "true",
              !comma.leadingTrivia.containsComments, !comma.trailingTrivia.containsComments,
              !right.leadingTrivia.containsComments, args.dropFirst().allSatisfy({ arg in
                  arg.tokens(viewMode: .sourceAccurate).allSatisfy {
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }
              }) else { return nil }
        self.call = call
        self.method = method
        self.limit = limit
        self.int = int
        maximum = maxAccess.declName.baseName
        let start = comma.positionAfterSkippingLeadingTrivia.utf8Offset
        removed = start..<right.positionAfterSkippingLeadingTrivia.utf8Offset
    }

    func canOmitDefaults(in file: URL, arguments: [String], bytes: [UInt8], types: SourceKitExpressionTypes) -> Bool {
        guard let original = symbol(at: method, file: file, arguments: arguments),
              original.components.count == 3, original.components.first == "Swift",
              ["Array", "ArraySlice", "ContiguousArray", "String", "Substring"].contains(original.components[1]),
              original.components.last == "split(separator:maxSplits:omittingEmptySubsequences:)",
              let declaration = original.declarationText, declaration.hasPrefix("func split(separator: "),
              declaration.contains(", maxSplits: Int = Int.max, omittingEmptySubsequences: Bool = true)"),
              symbol(at: int, file: file, arguments: arguments)?.components == ["Swift", "Int"],
              symbol(at: maximum, file: file, arguments: arguments)?.components == ["Swift", "Int", "max"],
              let result = types[call] else { return false }
        var edited = bytes
        edited.removeSubrange(removed)
        guard let contents = String(bytes: edited, encoding: .utf8) else { return false }
        let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = call.endPositionBeforeTrailingTrivia.utf8Offset - removed.count
        return file.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            symbol(at: method, file: virtual, arguments: inputs)?.preciseIdentifier == original.preciseIdentifier &&
                SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)[start..<end] == result
        }
    }

    private func symbol(at token: TokenSyntax, file: URL, arguments: [String]) -> ResolvedSymbolPath? {
        ResolvedSymbolPath(at: token, in: file, compilerArguments: arguments, requiringSystem: true)
    }
}

private extension ExprSyntax {
    var splitIntName: TokenSyntax? {
        if let name = `as`(DeclReferenceExprSyntax.self)?.baseName, name.text == "Int" {
            return name
        }
        guard let member = `as`(MemberAccessExprSyntax.self), member.declName.baseName.text == "Int",
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" else { return nil }
        return member.declName.baseName
    }
}
