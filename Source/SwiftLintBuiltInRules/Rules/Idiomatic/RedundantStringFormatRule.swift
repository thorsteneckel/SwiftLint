import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RedundantStringFormatRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_string_format",
        name: "Redundant String Format",
        description: "Use a String literal directly when Foundation has no format processing to perform",
        rationale: """
            Foundation returns the literal unchanged when it contains no percent signs and the call supplies
            no values or locale. A doubled percent sign still performs formatting. The analyzer checks the
            actual initializer and the decoded literal. At an overloaded or localizing API, keep the replacement
            explicitly typed as Swift.String to preserve overload selection.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            #"import Foundation; let rate = String(format: "100%%")"#,
            #"import Foundation; let item = String(format: "%d", 3)"#,
            #"import Foundation; let entry = String(format: NSLocalizedString("log", comment: ""))"#,
        ]),
        triggeringExamples: #examples([
            #"import Foundation; let label = ↓String(format: "Ready")"#,
            #"import Foundation; let label: String = .↓init(format: "Ready", arguments: [])"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = PlainFormatCalls(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        return finder.positions.compactMap { position in
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            )
            guard let response = try? request.sendIfNotDisabled() else { return nil }
            let secondary = response["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
            guard ([response] + secondary).contains(where: isFoundationStringFormat) else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: position)
            )
        }
    }

    private func isFoundationStringFormat(_ symbol: [String: any SourceKitRepresentable]) -> Bool {
        guard symbol["key.is_system"]?.isEqualTo(true) == true, symbol["key.modulename"] as? String == "Foundation",
              let usr = symbol["key.usr"] as? String else { return false }
        return usr.hasPrefix("s:SS10FoundationE6format")
    }
}

private final class PlainFormatCalls: SyntaxVisitor {
    var positions = [AbsolutePosition]()

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.trailingClosure == nil, let first = node.arguments.first, first.label?.text == "format",
              let literal = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              !literal.utf8.contains(0x25), node.arguments.dropFirst().allSatisfy(isEmptyOption),
              let callee = node.calledExpression.lastToken(viewMode: .sourceAccurate),
              ["String", "init"].contains(callee.text) else { return .visitChildren }
        positions.append(callee.positionAfterSkippingLeadingTrivia)
        return .visitChildren
    }

    private func isEmptyOption(_ argument: LabeledExprSyntax) -> Bool {
        switch argument.label?.text {
        case "arguments": return argument.expression.as(ArrayExprSyntax.self)?.elements.isEmpty == true
        case "locale": return argument.expression.is(NilLiteralExprSyntax.self)
        default: return false
        }
    }
}
