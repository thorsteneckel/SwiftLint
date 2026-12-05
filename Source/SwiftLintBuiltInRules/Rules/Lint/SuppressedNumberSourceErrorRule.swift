import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SuppressedNumberSourceErrorRule: AnalyzerRule {
    var configuration = IntegerParserConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "suppressed_number_source_error",
        name: "Suppressed Number Source Error",
        description: "Preserve text loading errors in throwing integer parsers that distinguish invalid digits",
        rationale: """
            List the module-qualified parser functions that promise to propagate a text source error under
            `parser_functions`, for example App.readCount(). Returning nil for invalid digits is compatible
            with the standard integer initializer. Placing try? around the initializer also converts errors
            from loading the string into nil. The analyzer verifies the selected initializer, the throwing
            source and the throwing form of the same expression. Functions that intentionally return nil
            for both cases can keep that contract.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.parserFunctions.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard let contract = IntegerParserResult(candidate.attempt, functions: configuration.parserFunctions,
                                                     path: path, arguments: compilerArguments),
                  contract.owner.signature.effectSpecifiers?.throwsClause?.throwsSpecifier.text == "throws",
                  candidate.matches(types, path: path, arguments: compilerArguments),
                  candidate.canPropagate(in: file, path: path, arguments: compilerArguments) else { return nil }
            let position = candidate.attempt.tryKeyword.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension SuppressedNumberSourceErrorRule {
    struct Candidate {
        let attempt: TryExprSyntax
        let question: TokenSyntax
        let conversion: FunctionCallExprSyntax
        let source: FunctionCallExprSyntax

        init?(_ attempt: TryExprSyntax) {
            guard let question = attempt.questionOrExclamationMark, question.tokenKind == .postfixQuestionMark,
                  let call = attempt.expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let first = call.arguments.first, first.label == nil,
                  call.arguments.count == 1 ||
                    (call.arguments.count == 2 && call.arguments.last?.label?.text == "radix")
            else { return nil }
            let loading = first.expression.as(TryExprSyntax.self)
            guard loading?.questionOrExclamationMark == nil,
                  let source = (loading?.expression ?? first.expression).as(FunctionCallExprSyntax.self),
                  source.trailingClosure == nil else { return nil }
            self.attempt = attempt
            self.question = question
            conversion = call
            self.source = source
        }

        func matches(_ types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
            guard let result = types[conversion], Self.results.contains(result), types[source] == "Swift.String",
                  let function = types[source.calledExpression], Self.throwsWhileLoading(function),
                  let constructor = conversion.calledExpression.lastToken(viewMode: .sourceAccurate),
                  let callee = source.calledExpression.lastToken(viewMode: .sourceAccurate),
                  let sourceSymbol = symbol(callee, at: path, arguments: arguments),
                  let declaration = sourceSymbol.value["key.annotated_decl"] as? String,
                  !declaration.contains("rethrows"), let selected = symbol(constructor, at: path, arguments: arguments)
            else { return false }
            return ([selected] + selected.secondarySymbols).contains { symbol in
                guard symbol.moduleName == "Swift", let usr = symbol.symbolIdentifier else { return false }
                let base = usr.components(separatedBy: "::").first
                return base == "s:s17FixedWidthIntegerPsEyxSgSScfc" ||
                    base == "s:s17FixedWidthIntegerPsE_5radixxSgqd___SitcSyRd__lufc"
            }
        }

        func canPropagate(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            var bytes = Array(file.contents.utf8)
            bytes.remove(at: question.positionAfterSkippingLeadingTrivia.utf8Offset)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { _, _ in true }
        }

        private static func throwsWhileLoading(_ signature: String) -> Bool {
            if signature.hasSuffix(" throws -> Swift.String") {
                return true
            }
            let suffix = #" throws\(([^()]+)\) -> Swift\.String$"#
            return signature.range(of: suffix, options: .regularExpression) != nil &&
                !signature.hasSuffix(" throws(Swift.Never) -> Swift.String")
        }

        private func symbol(_ token: TokenSyntax, at path: URL, arguments: [String]) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }

        private static let results = Set([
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
        ].map { "Swift.Optional<Swift.\($0)>" })
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: TryExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
