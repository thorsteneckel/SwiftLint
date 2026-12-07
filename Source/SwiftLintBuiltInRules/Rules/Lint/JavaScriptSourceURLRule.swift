import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct JavaScriptSourceURLRule: AnalyzerRule {
    var configuration = JavaScriptSourceURLConfiguration()

    static let description = RuleDescription(
        identifier: "javascript_source_url",
        name: "JavaScript Source URL",
        description: "Consider supplying the known source URL when evaluating a JavaScript resource",
        rationale: """
            This analyzer checks `JSContext.evaluateScript(_:)` when its script comes from a configured loader.
            Set `script_loader_usrs` to the exact SourceKit USRs of functions that take one unlabeled Foundation
            URL and return the script loaded from it. Configuration asserts that these URLs are safe to expose in
            diagnostics. The default list is empty. SourceKit must resolve both calls and the loader's URL-to-String
            signature; unknown types and unsupported signatures are skipped. Only the Foundation URL symbol spelling
            verified on Apple SDKs is recognized. The URL must be a variable passed directly to the loader. Direct
            `try` is supported; `try?` and `try!` are skipped. Anonymous scripts and calls already supplying
            `withSourceURL:` are ignored. The rule does not create URLs, include them in its diagnostic, or offer
            correction.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            """
            import JavaScriptCore
            func run(_ context: JSContext, _ script: String) { context.evaluateScript(script) }
            """.asExample(testOnLinux: false, testOnWindows: false),
            """
            import JavaScriptCore
            import Foundation
            func loadScript(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
            func run(_ context: JSContext, _ url: URL) { context.evaluateScript(loadScript(url)) }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ],
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.scriptLoaderUSRs.isEmpty, let path = file.path, !compilerArguments.isEmpty else {
            return []
        }
        let visitor = SourceURLCallVisitor()
        let candidates = visitor.walk(tree: file.syntaxTree, handler: \.candidates)
        func info(at position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            try? Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            ).sendIfNotDisabled()
        }
        return candidates.compactMap { candidate in
            guard let method = info(at: candidate.method),
                  method["key.usr"] as? String == "c:objc(cs)JSContext(im)evaluateScript:",
                  let isSystem = method["key.is_system"], isSystem.isEqualTo(true),
                  let loader = info(at: candidate.loader),
                  let usr = loader["key.usr"] as? String, configuration.scriptLoaderUSRs.contains(usr),
                  usr.contains("10Foundation3URLV"),
                  let type = loader["key.typename"] as? String,
                  ["(URL) -> String", "(URL) throws -> String"].contains(where: {
                      type == $0 || type.hasSuffix(" -> " + $0)
                  }) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.method)))
        }
    }
}

private final class SourceURLCallVisitor: SyntaxVisitor {
    private(set) var candidates: [(method: AbsolutePosition, loader: AbsolutePosition)] = []

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "evaluateScript", node.arguments.count == 1,
              let script = node.arguments.first, script.label == nil else { return }
        let expression: ExprSyntax
        if let attempt = script.expression.as(TryExprSyntax.self) {
            guard attempt.questionOrExclamationMark == nil else { return }
            expression = attempt.expression
        } else {
            expression = script.expression
        }
        guard let loader = expression.as(FunctionCallExprSyntax.self), loader.arguments.count == 1,
              let argument = loader.arguments.first, argument.label == nil,
              argument.expression.is(DeclReferenceExprSyntax.self) else { return }
        let loaderName: TokenSyntax
        if let reference = loader.calledExpression.as(DeclReferenceExprSyntax.self) {
            loaderName = reference.baseName
        } else if let access = loader.calledExpression.as(MemberAccessExprSyntax.self) {
            loaderName = access.declName.baseName
        } else {
            return
        }
        candidates.append((member.declName.baseName.positionAfterSkippingLeadingTrivia,
                           loaderName.positionAfterSkippingLeadingTrivia))
    }
}
