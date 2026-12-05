import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct WebKitCallbackErrorResultRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "webkit_callback_error_result",
        name: "WebKit Callback Error Result",
        description: "Use the throwing evaluateJavaScript overload to propagate the script evaluation error",
        rationale: """
            WKWebView reports a failed script evaluation through the error parameter of its completion handler.
            An async throwing wrapper that returns this error through a continuation makes the error look like a
            successful JavaScript result. This analyzer verifies the SDK callback, both continuation resumes and
            the availability of the equivalent async throws overload for the deployment target.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import WebKit
            @MainActor func evaluate(_ view: WKWebView, script: String) async throws -> Any? {
                try await view.evaluateJavaScript(script)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import WebKit
            @MainActor func evaluate(_ view: WKWebView, script: String) async throws -> Any? {
                try await withCheckedThrowingContinuation { continuation in
                    view.evaluateJavaScript(script) { result, error in
                        if let error {
                            continuation.↓resume(returning: error)
                        } else {
                            continuation.resume(returning: result)
                        }
                    }
                }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard finder.wrappers.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let source = Array(file.contents.utf8)
        return finder.wrappers.compactMap { wrapper in
            guard wrapper.hasNativeOverload(in: source, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: wrapper.errorResume.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var wrappers = [WebKitEvaluationWrapper]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let wrapper = WebKitEvaluationWrapper(node) {
                wrappers.append(wrapper)
            }
        }
    }
}

private struct WebKitEvaluationWrapper {
    let bridge: FunctionCallExprSyntax
    let bridgeName: TokenSyntax
    let receiver: DeclReferenceExprSyntax
    let evaluation: TokenSyntax
    let script: ExprSyntax
    let errorResume: TokenSyntax
    let resultResume: TokenSyntax

    init?(_ function: FunctionDeclSyntax) {
        guard function.signature.returnClause?.type.trimmedDescription == "Any?",
              let effects = function.signature.effectSpecifiers, effects.asyncSpecifier != nil,
              effects.throwsClause?.throwsSpecifier.tokenKind == .keyword(.throws),
              let expression = function.body?.statements.onlyElement?.evaluationExpression,
              let attempt = expression.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let awaited = attempt.expression.as(AwaitExprSyntax.self),
              let bridge = awaited.expression.as(FunctionCallExprSyntax.self), bridge.arguments.isEmpty,
              let bridgeName = bridge.calledExpression.lastToken(viewMode: .sourceAccurate),
              bridgeName.text == "withCheckedThrowingContinuation", let body = bridge.trailingClosure,
              let continuation = body.evaluationParameters?.onlyElement,
              let call = body.statements.onlyElement?.evaluationExpression?.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "evaluateJavaScript",
              let receiver = member.base?.as(DeclReferenceExprSyntax.self),
              let completion = call.evaluationCompletion, completion.script.isEvaluationInput(of: function),
              let names = completion.closure.evaluationParameters,
              names.count == 2, let value = names.first, let error = names.last,
              let flow = completion.closure.statements.onlyElement?.item.as(ExpressionStmtSyntax.self),
              let branch = flow.expression.as(IfExprSyntax.self),
              let verified = branch.evaluationError(named: error),
              let failure = branch.body.evaluationResume(on: continuation, returning: verified),
              let otherwise = branch.elseBody?.as(CodeBlockSyntax.self),
              let success = otherwise.evaluationResume(on: continuation, returning: value)
        else { return nil }
        self.bridge = bridge
        self.bridgeName = bridgeName
        self.receiver = receiver
        evaluation = member.declName.baseName
        script = completion.script
        errorResume = failure
        resultResume = success
    }

    func hasNativeOverload(in source: [UInt8], path: URL, arguments: [String]) -> Bool {
        let bridges: Set<String> = [
            "withCheckedThrowingContinuation(function:_:)",
            "withCheckedThrowingContinuation(isolation:function:_:)",
        ]
        let resumes = [errorResume, resultResume]
        guard bridgeName.isEvaluationSymbol(named: bridges, path: path, arguments: arguments),
              evaluation.isWebKitEvaluation(named: "evaluateJavaScript(_:completionHandler:)",
                                            path: path, arguments: arguments),
              resumes.allSatisfy({ token in
                  token.isEvaluationSymbol(named: ["resume(returning:)"], usr: "s:ScC6resume9returningyxn_tF",
                                           path: path, arguments: arguments)
              }) else { return false }

        let start = bridge.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = bridge.endPositionBeforeTrailingTrivia.utf8Offset
        let prefix = receiver.trimmedDescription + "."
        let replacement = prefix + "evaluateJavaScript(" + script.trimmedDescription + ")"
        var bytes = source
        bytes.replaceSubrange(start..<end, with: replacement.utf8)
        guard let contents = String(bytes: bytes, encoding: .utf8) else { return false }
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let offset = start + prefix.utf8.count
            let token = TokenSyntax.identifier("evaluateJavaScript").with(\.leadingTrivia, .spaces(offset))
            return token.isWebKitEvaluation(named: "evaluateJavaScript(_:)", path: virtual, arguments: inputs)
        }
    }
}

private extension CodeBlockItemSyntax {
    var evaluationExpression: ExprSyntax? {
        item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self)
    }
}

private extension ClosureExprSyntax {
    var evaluationParameters: [String]? {
        guard let signature, signature.capture == nil else { return nil }
        switch signature.parameterClause {
        case let .simpleInput(parameters):
            return parameters.map(\.name.text)
        case let .parameterClause(clause):
            return clause.parameters.map { ($0.secondName ?? $0.firstName).text }
        default:
            return nil
        }
    }
}

private extension FunctionCallExprSyntax {
    var evaluationCompletion: (script: ExprSyntax, closure: ClosureExprSyntax)? {
        guard let script = arguments.first, script.label == nil else { return nil }
        if arguments.count == 1, let trailingClosure {
            return (script.expression, trailingClosure)
        }
        guard arguments.count == 2, trailingClosure == nil, let handler = arguments.last,
              handler.label?.text == "completionHandler", let closure = handler.expression.as(ClosureExprSyntax.self)
        else { return nil }
        return (script.expression, closure)
    }
}

private extension ExprSyntax {
    func isEvaluationInput(of function: FunctionDeclSyntax) -> Bool {
        if let literal = `as`(StringLiteralExprSyntax.self) {
            return literal.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
        }
        guard let reference = `as`(DeclReferenceExprSyntax.self) else { return false }
        return function.signature.parameterClause.parameters.contains {
            ($0.secondName ?? $0.firstName).text == reference.baseName.text && $0.modifiers.isEmpty &&
                ["String", "Swift.String"].contains($0.type.trimmedDescription)
        }
    }
}

private extension IfExprSyntax {
    func evaluationError(named name: String) -> String? {
        guard let binding = conditions.onlyElement?.condition.as(OptionalBindingConditionSyntax.self),
              binding.bindingSpecifier.tokenKind == .keyword(.let),
              let local = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return nil }
        if let source = binding.initializer?.value.as(DeclReferenceExprSyntax.self) {
            return source.baseName.text == name ? local : nil
        }
        return binding.initializer == nil && local == name ? local : nil
    }
}

private extension CodeBlockSyntax {
    func evaluationResume(on continuation: String, returning value: String) -> TokenSyntax? {
        guard let call = statements.onlyElement?.evaluationExpression?.as(FunctionCallExprSyntax.self),
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "resume",
              method.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == continuation,
              let arg = call.arguments.onlyElement, arg.label?.text == "returning",
              arg.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == value else { return nil }
        return method.declName.baseName
    }
}

private extension TokenSyntax {
    func isWebKitEvaluation(named name: String, path: URL, arguments: [String]) -> Bool {
        isEvaluationSymbol(named: [name], usr: "c:objc(cs)WKWebView(im)evaluateJavaScript:completionHandler:",
                           modules: ["WebKit.WKWebView", "WebKit"], path: path, arguments: arguments)
    }

    func isEvaluationSymbol(
        named names: Set<String>,
        usr: String? = nil,
        modules: Set<String> = ["Swift", "_Concurrency"],
        path: URL,
        arguments: [String]
    ) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
              let module = info["key.modulename"] as? String, modules.contains(module),
              let name = info["key.name"] as? String, names.contains(name) else { return false }
        return usr == nil || info["key.usr"] as? String == usr
    }
}
