import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct UnusedVaporParameterRule: AnalyzerRule {
    var configuration = UnusedVaporParameterConfiguration()
    static let description = RuleDescription(
        identifier: "unused_vapor_parameter",
        name: "Unused Vapor Parameter",
        description: "Review unused named path parameters in explicitly configured Vapor routes",
        kind: .lint,
        nonTriggeringExamples: #examples(["app.get(\"users\", \":id\") { req in req.parameters.get(\"id\") }"]),
        triggeringExamples: [], requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path?.filepath, !compilerArguments.isEmpty else { return [] }
        let visitor = UnusedVaporParameterVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            func cursor(_ position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
                try? Request.cursorInfoWithoutSymbolGraph(
                    file: path, offset: ByteCount(position), arguments: compilerArguments
                ).sendIfNotDisabled()
            }
            guard !configuration.intentionalParameters.contains(candidate.name),
                  let registration = cursor(candidate.registration),
                  let registrationUSR = registration["key.usr"] as? String,
                  configuration.completeRegistrationUSRs.contains(registrationUSR),
                  let method = cursor(candidate.method), let methodUSR = method["key.usr"] as? String,
                  configuration.vaporGetUSRs.contains(methodUSR),
                  method["key.modulename"] as? String == "Vapor",
                  method["key.name"] as? String == "get(_:use:)",
                  let receiver = cursor(candidate.receiver), let type = receiver["key.typename"] as? String,
                  ["Application", "Vapor.Application"].contains(type) else { return nil }
            if let groupedPosition = candidate.grouped {
                guard let grouped = cursor(groupedPosition), let usr = grouped["key.usr"] as? String,
                      configuration.vaporGroupedUSRs.contains(usr),
                      grouped["key.modulename"] as? String == "Vapor",
                      grouped["key.name"] as? String == "grouped(_:)" else { return nil }
            }
            return StyleViolation(ruleDescription: Self.description,
                                  severity: configuration.severityConfiguration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.position)),
                                  reason: "Route parameter '\(candidate.name)' is not used by the handler")
        }
    }
}

final class UnusedVaporParameterVisitor: SyntaxVisitor {
    struct Candidate {
        let registration: AbsolutePosition
        let method: AbsolutePosition
        let receiver: AbsolutePosition
        let grouped: AbsolutePosition?
        let position: AbsolutePosition
        let name: String
    }

    private(set) var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionDeclSyntax) {
        guard let statements = node.body?.statements else { return }
        for statement in statements {
            guard let call = statement.item.as(FunctionCallExprSyntax.self),
                  let method = call.calledExpression.as(MemberAccessExprSyntax.self),
                  method.declName.baseName.text == "get",
                  let base = method.base,
                  let closure = call.trailingClosure, closure.statements.count == 1,
                  let item = closure.statements.first?.item,
                  let result = item.as(ReturnStmtSyntax.self)?.expression?.as(StringLiteralExprSyntax.self) ??
                    item.as(StringLiteralExprSyntax.self),
                  result.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }),
                  call.arguments.allSatisfy(isPlainPath)
            else { continue }
            let receiver: DeclReferenceExprSyntax
            let grouped: TokenSyntax?
            var arguments = Array(call.arguments)
            if let direct = base.as(DeclReferenceExprSyntax.self) {
                receiver = direct
                grouped = nil
            } else if let groupCall = base.as(FunctionCallExprSyntax.self),
                      let groupMember = groupCall.calledExpression.as(MemberAccessExprSyntax.self),
                      groupMember.declName.baseName.text == "grouped",
                      let application = groupMember.base?.as(DeclReferenceExprSyntax.self),
                      groupCall.trailingClosure == nil,
                      groupCall.arguments.allSatisfy(isPlainPath) {
                receiver = application
                grouped = groupMember.declName.baseName
                arguments = Array(groupCall.arguments) + arguments
            } else {
                continue
            }
            for argument in arguments {
                guard let literal = argument.expression.as(StringLiteralExprSyntax.self),
                      literal.openingPounds == nil, literal.segments.count == 1,
                      let segment = literal.segments.first?.as(StringSegmentSyntax.self) else { continue }
                let text = segment.content.text
                guard text.hasPrefix(":"), text.count > 1,
                      text.dropFirst().allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { continue }
                candidates.append(Candidate(registration: node.name.positionAfterSkippingLeadingTrivia,
                                            method: method.declName.baseName.positionAfterSkippingLeadingTrivia,
                                            receiver: receiver.baseName.positionAfterSkippingLeadingTrivia,
                                            grouped: grouped?.positionAfterSkippingLeadingTrivia,
                                            position: segment.content.positionAfterSkippingLeadingTrivia,
                                            name: String(text.dropFirst())))
            }
        }
    }

    private func isPlainPath(_ argument: LabeledExprSyntax) -> Bool {
        guard argument.label == nil, let literal = argument.expression.as(StringLiteralExprSyntax.self),
              literal.openingPounds == nil, literal.segments.count == 1,
              literal.segments.first?.is(StringSegmentSyntax.self) == true else { return false }
        return true
    }
}
