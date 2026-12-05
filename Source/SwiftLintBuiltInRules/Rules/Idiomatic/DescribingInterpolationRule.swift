import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DescribingInterpolationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "describing_interpolation",
        name: "Describing Interpolation",
        description: "Interpolate a standard value directly when String(describing:) produces the same representation",
        rationale: """
            Standard string, character, integer, floating-point, and Boolean variables already have a
            textual representation in ordinary interpolation. The analyzer compares the standard conversion
            and interpolation overloads and preserves user-defined behavior, privacy annotations, and
            localized API arguments. Reflection and custom value descriptions have different contracts.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            #"func f(_ n: Int) -> String { "\(String(reflecting: n))" }"#,
            #"func f<T>(_ value: T) -> String { "\(String(describing: value))" }"#,
        ]),
        triggeringExamples: #examples([
            #"func f(_ n: Int) -> String { "item \(↓String(describing: n))" }"#,
            #"func f(_ s: String) -> String { "\(↓Swift.String(describing: s))" }"#,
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
        let appends = StandardStringInterpolation.standardAppends(
            in: file, path: path, compilerArguments: compilerArguments
        )
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            let appendOffset = candidate.segment.leftParen.positionAfterSkippingLeadingTrivia.utf8Offset
            guard types[candidate.literal] == "Swift.String", types[candidate.call] == "Swift.String",
                  let type = types[candidate.value], Self.valueTypes.contains(type),
                  appends.contains(ByteCount(appendOffset)),
                  candidate.hasMatchingInterpolation(in: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let position = candidate.call.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private static let valueTypes = Set([
        "String",
        "Substring",
        "Character",
        "Bool",
        "Float",
        "Double",
        "Int",
        "UInt",
        "Int8",
        "UInt8",
        "Int16",
        "UInt16",
        "Int32",
        "UInt32",
        "Int64",
        "UInt64",
        "Int128",
        "UInt128",
    ].map { "Swift.\($0)" })
}

private extension DescribingInterpolationRule {
    struct Candidate {
        let literal: StringLiteralExprSyntax
        let segment: ExpressionSegmentSyntax
        let call: FunctionCallExprSyntax
        let name: TokenSyntax
        let value: DeclReferenceExprSyntax

        private static let conversions = [
            "s:SS10describingSSx_tcs23CustomStringConvertibleRzlufc":
                "s:s26DefaultStringInterpolationV06appendC0yyxs06CustomB11ConvertibleRzlF",
            "s:SS10describingSSx_tcs23CustomStringConvertibleRzs20TextOutputStreamableRzlufc":
                "s:s26DefaultStringInterpolationV06appendC0yyxs06CustomB11ConvertibleRzs20TextOutputStreamableRzlF",
        ]

        func selectedInterpolation(in path: URL, arguments: [String]) -> String? {
            let symbol = { (token: TokenSyntax) in
                StandardStringInterpolation.symbol(at: token, path: path, compilerArguments: arguments)
            }
            guard let constructor = symbol(name), let variable = symbol(value.baseName),
                  variable.kind?.hasPrefix("source.lang.swift.ref.var.") == true else { return nil }
            return ([constructor] + constructor.secondarySymbols).compactMap { symbol in
                guard let usr = symbol.symbolIdentifier else { return nil }
                return Self.conversions[usr]
            }.onlyElement
        }

        func hasMatchingInterpolation(in contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            guard let expected = selectedInterpolation(in: path, arguments: arguments) else { return false }
            // SourceKit exposes the implicit append method at the opening parenthesis of an assignment.
            // Keep the original variable in lexical scope and resolve the simplified interpolation there.
            let operand = value.trimmedDescription
            let scratch = operand.trimmingCharacters(in: CharacterSet(charactersIn: "`")) == "_swiftlintText"
                ? "_swiftlintText2" : "_swiftlintText"
            let prefix = "({ () -> Swift.String in var \(scratch) = \"\"; \(scratch) = \"\\"
            let probe = prefix + "(\(operand))\"; return \(scratch) }())"
            let start = literal.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = literal.endPositionBeforeTrailingTrivia.utf8Offset
            guard end <= contents.count else { return false }
            var bytes = contents
            bytes.replaceSubrange(start..<end, with: probe.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) {
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: $0.filepath, offset: ByteCount(start + prefix.utf8.count), arguments: $1
                )
                return (try? request.sendIfNotDisabled())?["key.usr"]?.isEqualTo(expected) == true
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ segment: ExpressionSegmentSyntax) {
            guard let literal = segment.parent?.parent?.as(StringLiteralExprSyntax.self), Self.isOrdinary(literal),
                  let entry = segment.expressions.onlyElement, entry.label == nil,
                  let call = entry.expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let argument = call.arguments.onlyElement, argument.label?.text == "describing",
                  let value = argument.expression.as(DeclReferenceExprSyntax.self),
                  let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                      call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  call.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return }
            candidates.append(Candidate(literal: literal, segment: segment, call: call, name: name, value: value))
        }

        private static func isOrdinary(_ literal: StringLiteralExprSyntax) -> Bool {
            if literal.parent?.is(ReturnStmtSyntax.self) == true {
                return true
            }
            if let initializer = literal.parent?.as(InitializerClauseSyntax.self) {
                return initializer.parent?.is(PatternBindingSyntax.self) == true
            }
            if let assignment = literal.parent?.as(InfixOperatorExprSyntax.self) {
                return assignment.operator.is(AssignmentExprSyntax.self) && assignment.rightOperand.id == literal.id
            }
            return literal.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent?.as(CodeBlockSyntax.self)?
                .parent?.is(FunctionDeclSyntax.self) == true
        }
    }
}
