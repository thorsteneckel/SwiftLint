import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct VaporErrorDisclosureRule: AnalyzerRule {
    var configuration = VaporErrorDisclosureConfiguration()
    static let description = RuleDescription(
        identifier: "vapor_error_disclosure",
        name: "Vapor Error Disclosure",
        description: "Review reflected errors in explicitly configured Vapor middleware setup functions",
        rationale: """
            Configured registration and error-parameter USRs are project assertions about production relevance.
            The rule checks a direct, single-statement middleware registration and response body. It does not
            prove that a setup function is called, that middleware handles a request, or its effective order.
            Conditional paths and indirect flows are unverified. No correction is offered.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples(["logger.error(String(reflecting: error))"]),
        triggeringExamples: [], requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path?.filepath, !compilerArguments.isEmpty else { return [] }
        let visitor = VaporErrorDisclosureVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            func cursor(_ position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
                try? Request.cursorInfoWithoutSymbolGraph(
                    file: path, offset: ByteCount(position), arguments: compilerArguments
                ).sendIfNotDisabled()
            }
            guard let registration = cursor(candidate.registration),
                  let registrationUSR = registration["key.usr"] as? String,
                  configuration.productionRegistrationUSRs.contains(registrationUSR),
                  let error = cursor(candidate.error), let errorUSR = error["key.usr"] as? String,
                  configuration.errorParameterUSRs.contains(errorUSR),
                  let declaredError = cursor(candidate.errorDeclaration),
                  let declaredUSR = declaredError["key.usr"] as? String, declaredUSR == errorUSR,
                  let errorKind = error["key.kind"] as? String,
                  errorKind == "source.lang.swift.ref.var.local",
                  let use = cursor(candidate.use), Self.belongsToVapor(use, symbol: "use"),
                  let middleware = cursor(candidate.middleware),
                  Self.belongsToVapor(middleware, symbol: "ErrorMiddleware"),
                  let response = cursor(candidate.response), Self.belongsToVapor(response, symbol: "Response"),
                  let body = cursor(candidate.body), Self.belongsToVapor(body, symbol: "Body"),
                  let reflecting = cursor(candidate.reflecting), Self.isStandardReflectingInitializer(reflecting)
            else { return nil }
            return StyleViolation(ruleDescription: Self.description,
                                  severity: configuration.severityConfiguration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.reflecting)))
        }
    }

    static func isStandardReflectingInitializer(_ response: [String: any SourceKitRepresentable]) -> Bool {
        guard let typeUSR = response["key.usr"] as? String, typeUSR == "s:SS" else { return false }
        return SourceKittenDictionary(response).secondarySymbols.contains { symbol in
            guard let usr = symbol.value["key.usr"] as? String,
                  let system = symbol.value["key.is_system"] else { return false }
            return usr == "s:SS10reflectingSSx_tclufc" && system.isEqualTo(true)
        }
    }

    static func belongsToVapor(_ response: [String: any SourceKitRepresentable], symbol: String) -> Bool {
        guard let module = response["key.modulename"] as? String, module == "Vapor",
              let usr = response["key.usr"] as? String, usr.hasPrefix("s:5Vapor") else { return false }
        return usr.contains("\(symbol.utf8.count)\(symbol)")
    }
}

final class VaporErrorDisclosureVisitor: SyntaxVisitor {
    struct Candidate {
        let registration: AbsolutePosition
        let use: AbsolutePosition
        let middleware: AbsolutePosition
        let response: AbsolutePosition
        let body: AbsolutePosition
        let reflecting: AbsolutePosition
        let error: AbsolutePosition
        let errorDeclaration: AbsolutePosition
    }

    private(set) var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionDeclSyntax) {
        // The configured setup is a project assertion, not proof that it is called or effective.
        guard let statements = node.body?.statements, statements.count == 1 else { return }
        for statement in statements {
            guard let call = statement.item.as(FunctionCallExprSyntax.self),
                  let use = call.calledExpression.as(MemberAccessExprSyntax.self), use.declName.baseName.text == "use",
                  let argument = call.arguments.first, call.arguments.count == 1,
                  let middlewareCall = argument.expression.as(FunctionCallExprSyntax.self),
                  let middleware = middlewareCall.calledExpression.as(DeclReferenceExprSyntax.self),
                  middleware.baseName.text == "ErrorMiddleware", middlewareCall.arguments.isEmpty,
                  let closure = middlewareCall.trailingClosure, closure.statements.count == 1,
                  let parameters = closure.signature?.parameterClause?.as(ClosureShorthandParameterListSyntax.self),
                  parameters.count == 2, let errorParameter = parameters.last,
                  let item = closure.statements.first?.item,
                  let responseCall = item.as(ReturnStmtSyntax.self)?.expression?.as(FunctionCallExprSyntax.self) ??
                    item.as(FunctionCallExprSyntax.self),
                  let response = responseCall.calledExpression.as(DeclReferenceExprSyntax.self),
                  response.baseName.text == "Response",
                  let bodyArgument = responseCall.arguments.first(where: { $0.label?.text == "body" }),
                  let bodyCall = bodyArgument.expression.as(FunctionCallExprSyntax.self),
                  let body = bodyCall.calledExpression.as(MemberAccessExprSyntax.self),
                  body.base == nil, body.declName.baseName.text == "init", bodyCall.arguments.count == 1,
                  let string = bodyCall.arguments.first, string.label?.text == "string",
                  let reflectCall = string.expression.as(FunctionCallExprSyntax.self),
                  let reflect = reflectCall.calledExpression.as(DeclReferenceExprSyntax.self),
                  reflect.baseName.text == "String", reflectCall.arguments.count == 1,
                  let errorArgument = reflectCall.arguments.first, errorArgument.label?.text == "reflecting",
                  let error = errorArgument.expression.as(DeclReferenceExprSyntax.self),
                  error.baseName.text == errorParameter.name.text else { continue }
            candidates.append(Candidate(registration: node.name.positionAfterSkippingLeadingTrivia,
                                        use: use.declName.baseName.positionAfterSkippingLeadingTrivia,
                                        middleware: middleware.baseName.positionAfterSkippingLeadingTrivia,
                                        response: response.baseName.positionAfterSkippingLeadingTrivia,
                                        body: body.declName.baseName.positionAfterSkippingLeadingTrivia,
                                        reflecting: reflect.baseName.positionAfterSkippingLeadingTrivia,
                                        error: error.baseName.positionAfterSkippingLeadingTrivia,
                                        errorDeclaration: errorParameter.name.positionAfterSkippingLeadingTrivia))
        }
    }
}
