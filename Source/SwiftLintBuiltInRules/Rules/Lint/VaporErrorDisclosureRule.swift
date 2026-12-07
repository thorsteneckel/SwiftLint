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
            Configured registration and error-parameter USRs identify the setup and error parameter. The rule
            checks a single direct registration, or a default handler followed by that registration on the same
            application. A direct Vapor production-environment guard is also supported. It does not prove that the
            setup is called, that middleware handles a request, or the effective order outside this local sequence.
            Other conditions, middleware arrangements and indirect flows remain unverified. No correction is offered.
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
                  let property = cursor(candidate.applicationMiddleware),
                  Self.isApplicationMiddleware(property),
                  let use = cursor(candidate.use), Self.belongsToVapor(use, symbol: "use"),
                  let middleware = cursor(candidate.middleware),
                  Self.belongsToVapor(middleware, symbol: "ErrorMiddleware"),
                  let response = cursor(candidate.response), Self.belongsToVapor(response, symbol: "Response"),
                  let body = cursor(candidate.body), Self.belongsToVapor(body, symbol: "Body"),
                  let reflecting = cursor(candidate.reflecting), Self.isStandardReflectingInitializer(reflecting)
            else { return nil }
            if let condition = candidate.productionCondition {
                guard let environment = cursor(condition.environment),
                      Self.belongsToVapor(environment, symbol: "environment"),
                      let production = cursor(condition.production),
                      Self.belongsToVapor(production, symbol: "production"),
                      let comparison = cursor(condition.comparison),
                      Self.belongsToVapor(comparison, symbol: "Environment"),
                      (comparison["key.name"] as? String)?.hasPrefix("==") == true else { return nil }
            }
            if let prior = candidate.priorDefault {
                guard let priorProperty = cursor(prior.property), Self.isApplicationMiddleware(priorProperty),
                      let priorUse = cursor(prior.use), Self.belongsToVapor(priorUse, symbol: "use"),
                      let priorDefault = cursor(prior.defaultHandler),
                      Self.belongsToVapor(priorDefault, symbol: "default") else { return nil }
            }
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

    static func isApplicationMiddleware(_ response: [String: any SourceKitRepresentable]) -> Bool {
        response["key.usr"] as? String == "s:5Vapor11ApplicationC10middlewareAA11MiddlewaresVvp" &&
            response["key.modulename"] as? String == "Vapor"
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
        let applicationMiddleware: AbsolutePosition
        let middleware: AbsolutePosition
        let response: AbsolutePosition
        let body: AbsolutePosition
        let reflecting: AbsolutePosition
        let error: AbsolutePosition
        let errorDeclaration: AbsolutePosition
        let productionCondition: (environment: AbsolutePosition, production: AbsolutePosition,
                                  comparison: AbsolutePosition)?
        let priorDefault: (use: AbsolutePosition, defaultHandler: AbsolutePosition, property: AbsolutePosition)?
    }

    private(set) var candidates: [Candidate] = []

    private func priorDefault(
        in registrations: [CodeBlockItemSyntax], application: String
    ) -> (value: (use: AbsolutePosition, defaultHandler: AbsolutePosition, property: AbsolutePosition)?, Void)? {
        guard registrations.count == 2 else { return (nil, ()) }
        guard let first = registrations[0].item.as(FunctionCallExprSyntax.self),
              let use = first.calledExpression.as(MemberAccessExprSyntax.self),
              use.declName.baseName.text == "use", first.arguments.count == 1,
              let middleware = use.base?.as(MemberAccessExprSyntax.self),
              middleware.declName.baseName.text == "middleware",
              middleware.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == application,
              let defaultCall = first.arguments.first?.expression.as(FunctionCallExprSyntax.self),
              let defaultMember = defaultCall.calledExpression.as(MemberAccessExprSyntax.self),
              defaultMember.declName.baseName.text == "default",
              defaultMember.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "ErrorMiddleware",
              defaultCall.arguments.count == 1, defaultCall.arguments.first?.label?.text == "environment",
              let defaultEnvironment = defaultCall.arguments.first?.expression.as(MemberAccessExprSyntax.self),
              defaultEnvironment.declName.baseName.text == "environment",
              defaultEnvironment.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == application
        else { return nil }
        return ((use.declName.baseName.positionAfterSkippingLeadingTrivia,
                 defaultMember.declName.baseName.positionAfterSkippingLeadingTrivia,
                 middleware.declName.baseName.positionAfterSkippingLeadingTrivia), ())
    }

    private func guardedRegistrations(_ branch: IfExprSyntax)
        -> (registrations: [CodeBlockItemSyntax], condition: (AbsolutePosition, AbsolutePosition, AbsolutePosition))? {
        guard branch.elseBody == nil, branch.conditions.count == 1,
              let condition = branch.conditions.first?.condition.as(ExprSyntax.self)?.as(SequenceExprSyntax.self),
              condition.elements.count == 3 else { return nil }
        let elements = Array(condition.elements)
        guard let environment = elements[0].as(MemberAccessExprSyntax.self),
              environment.declName.baseName.text == "environment",
              let application = environment.base?.as(DeclReferenceExprSyntax.self),
              let comparison = elements[1].as(BinaryOperatorExprSyntax.self), comparison.operator.text == "==",
              let production = elements[2].as(MemberAccessExprSyntax.self), production.base == nil,
              production.declName.baseName.text == "production",
              (1...2).contains(branch.body.statements.count),
              let last = branch.body.statements.last?.item.as(FunctionCallExprSyntax.self),
              let lastUse = last.calledExpression.as(MemberAccessExprSyntax.self),
              let middleware = lastUse.base?.as(MemberAccessExprSyntax.self),
              middleware.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == application.baseName.text
        else { return nil }
        let evidence = (environment.declName.baseName.positionAfterSkippingLeadingTrivia,
                         production.declName.baseName.positionAfterSkippingLeadingTrivia,
                         comparison.operator.positionAfterSkippingLeadingTrivia)
        return (Array(branch.body.statements), evidence)
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        guard let statements = node.body?.statements, (1...2).contains(statements.count) else { return }
        var productionCondition: (environment: AbsolutePosition, production: AbsolutePosition,
                                  comparison: AbsolutePosition)?
        let registrations: [CodeBlockItemSyntax]
        if statements.count == 1,
           let expression = statements.first?.item.as(ExpressionStmtSyntax.self)?.expression,
           let branch = expression.as(IfExprSyntax.self) {
            guard let guarded = guardedRegistrations(branch) else { return }
            productionCondition = guarded.condition
            registrations = guarded.registrations
        } else {
            registrations = Array(statements)
        }
        guard let last = registrations.last?.item.as(FunctionCallExprSyntax.self),
              let lastUse = last.calledExpression.as(MemberAccessExprSyntax.self),
              let middleware = lastUse.base?.as(MemberAccessExprSyntax.self),
              let application = middleware.base?.as(DeclReferenceExprSyntax.self),
              let previous = priorDefault(in: registrations, application: application.baseName.text) else { return }
        for statement in registrations.suffix(1) {
            guard let call = statement.item.as(FunctionCallExprSyntax.self),
                  let use = call.calledExpression.as(MemberAccessExprSyntax.self), use.declName.baseName.text == "use",
                  let middlewareBase = use.base?.as(MemberAccessExprSyntax.self),
                  middlewareBase.declName.baseName.text == "middleware",
                  middlewareBase.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == application.baseName.text,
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
                                        applicationMiddleware: middlewareBase.declName.baseName
                                            .positionAfterSkippingLeadingTrivia,
                                        middleware: middleware.baseName.positionAfterSkippingLeadingTrivia,
                                        response: response.baseName.positionAfterSkippingLeadingTrivia,
                                        body: body.declName.baseName.positionAfterSkippingLeadingTrivia,
                                        reflecting: reflect.baseName.positionAfterSkippingLeadingTrivia,
                                        error: error.baseName.positionAfterSkippingLeadingTrivia,
                                        errorDeclaration: errorParameter.name.positionAfterSkippingLeadingTrivia,
                                        productionCondition: productionCondition,
                                        priorDefault: previous.value))
        }
    }
}
