import Foundation
import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct DynamicJavaScriptEvaluationRule: AnalyzerRule {
    var configuration = DynamicJavaScriptEvaluationConfiguration()

    static let description = RuleDescription(
        identifier: "dynamic_javascript_evaluation",
        name: "Dynamic JavaScript Evaluation",
        description: "Review explicitly identified external input passed into JavaScript evaluation",
        rationale: """
            Configure `source_parameter_usrs` with the SourceKit USRs of function parameters to review.
            The rule checks direct parameter values and direct interpolation into script literals at
            JavaScriptCore and WebKit evaluation APIs. Manual review remains necessary for aliases,
            concatenation, transformations, sanitizers, resource loading, and cross-function flows.
            USRs encode module and declaration identity and require updates when signatures change.
            WebKit can bind arguments separately when the API and deployment target support them.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import JavaScriptCore\nfunc f(_ context: JSContext) { context.evaluateScript(\"1 + 1\") }",
        ]),
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    private static let sinks: Set<String> = [
        "c:objc(cs)JSContext(im)evaluateScript:",
        "c:objc(cs)JSContext(im)evaluateScript:withSourceURL:",
        "c:objc(cs)WKWebView(im)evaluateJavaScript:completionHandler:",
        "s:So9WKWebViewC6WebKitE18evaluateJavaScript_2inAE17completionHandlerySS_"
            + "So11WKFrameInfoCSgSo14WKContentWorldCys6ResultOyyps5Error_pGcSgtF",
        "s:So9WKWebViewC6WebKitE18evaluateJavaScript_2in12contentWorldypSgSS_So11WKFrameInfoCSgSo09WKContentJ0CtYaKF",
    ]

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !compilerArguments.isEmpty, !configuration.sourceParameterUSRs.isEmpty
        else { return [] }
        func info(_ position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            )
            return try? request.sendIfNotDisabled()
        }
        let visitor = ScriptVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            guard let sink = info(candidate.sink), let system = sink["key.is_system"], system.isEqualTo(true),
                  let usr = sink["key.usr"] as? String, Self.sinks.contains(usr),
                  candidate.sources.contains(where: { position in
                      guard let source = info(position),
                            (source["key.kind"] as? String) == "source.lang.swift.ref.var.local",
                            let sourceUSR = source["key.usr"] as? String else { return false }
                      return configuration.sourceParameterUSRs.contains(sourceUSR)
                  }) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.sink))
        }
    }
}

private final class ScriptVisitor: SyntaxVisitor {
    struct Candidate {
        let sink: AbsolutePosition
        let sources: [AbsolutePosition]
    }

    var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              ["evaluateScript", "evaluateJavaScript"].contains(member.declName.baseName.text),
              let script = node.arguments.first, script.label == nil else { return }
        let sources = sourcePositions(script.expression)
        guard !sources.isEmpty else { return }
        candidates.append(Candidate(sink: member.declName.positionAfterSkippingLeadingTrivia, sources: sources))
    }

    private func sourcePositions(_ expression: ExprSyntax) -> [AbsolutePosition] {
        if let reference = expression.as(DeclReferenceExprSyntax.self),
           let identifier = Identifier(reference.baseName) {
            for result in reference.lookup(identifier) {
                switch result {
                case let .fromScope(_, names):
                    return names.first?.syntax.is(FunctionParameterSyntax.self) == true ?
                        [reference.positionAfterSkippingLeadingTrivia] : []
                case .lookForImplicitClosureParameters: continue
                default: return []
                }
            }
        }
        guard let literal = expression.as(StringLiteralExprSyntax.self) else { return [] }
        return literal.segments.flatMap { segment -> [AbsolutePosition] in
            guard let interpolation = segment.as(ExpressionSegmentSyntax.self),
                  let argument = interpolation.expressions.onlyElement else { return [] }
            return sourcePositions(argument.expression)
        }
    }
}
