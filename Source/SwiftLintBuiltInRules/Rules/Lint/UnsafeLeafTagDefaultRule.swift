import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct UnsafeLeafTagDefaultRule: AnalyzerRule {
    var configuration = UnsafeLeafTagDefaultConfiguration()
    static let description = RuleDescription(
        identifier: "unsafe_leaf_tag_default",
        name: "Unsafe Leaf Tag Default",
        description: "Review unescaped dynamic output from configured HTML Leaf tags",
        kind: .lint,
        nonTriggeringExamples: #examples(["struct Tag: LeafTag {}"]),
        triggeringExamples: [], requiresFileOnDisk: true
    )

    // Validate all symbol identities before reporting either supported path.
    // swiftlint:disable:next function_body_length
    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path?.filepath, !compilerArguments.isEmpty else { return [] }
        func cursor(_ position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            try? Request.cursorInfoWithoutSymbolGraph(
                file: path, offset: ByteCount(position), arguments: compilerArguments
            ).sendIfNotDisabled()
        }
        let visitor = UnsafeLeafTagDefaultVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        var violations: [StyleViolation] = visitor.candidates.compactMap { candidate in
            guard let tag = cursor(candidate.tag), let tagUSR = tag["key.usr"] as? String,
                  configuration.htmlDefaultRegisteredTagUSRs.contains(tagUSR),
                  let marker = cursor(candidate.marker), Self.isLeafKit(marker, name: "UnsafeUnescapedLeafTag"),
                  let context = cursor(candidate.contextType), Self.isLeafKit(context, name: "LeafContext"),
                  let result = cursor(candidate.returnType), Self.isLeafKit(result, name: "LeafData"),
                  let argument = cursor(candidate.argument), let argumentUSR = argument["key.usr"] as? String,
                  let declared = cursor(candidate.parameter), (declared["key.usr"] as? String) == argumentUSR,
                  let parameters = cursor(candidate.parameters), Self.isLeafKit(parameters, name: "parameters"),
                  let value = cursor(candidate.value), Self.isLeafKit(value, name: "string"),
                  let output = cursor(candidate.output), Self.isLeafKit(output, name: "string(_:)") else { return nil }
            return StyleViolation(ruleDescription: Self.description,
                                  severity: configuration.severityConfiguration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.value)))
        }
        let registrations = LeafDefaultRegistrationVisitor(viewMode: .sourceAccurate)
        registrations.walk(file.syntaxTree)
        var reported: Set<AbsolutePosition> = []
        for registration in registrations.registrations {
            guard let functionUSR = cursor(registration.function)?["key.usr"] as? String,
                  configuration.productionRegistrationUSRs.contains(functionUSR),
                  let renderer = cursor(registration.renderer),
                  SourceKittenDictionary(renderer).secondarySymbols.contains(where: {
                      Self.isLeafKit($0.value, name: "init(configuration:tags:cache:sources:eventLoop:userInfo:)")
                  }),
                  let constructor = cursor(registration.constructor),
                  let tagUSR = constructor["key.usr"] as? String,
                  configuration.htmlDefaultRegisteredTagUSRs.contains(tagUSR) else { continue }
            for tag in registrations.tags where tag.name == registration.name &&
                (registration.label == nil || registration.label == tag.label) {
                guard cursor(tag.declaration)?["key.usr"] as? String == tagUSR,
                      let initializerUSR = cursor(tag.initializer)?["key.usr"] as? String,
                      SourceKittenDictionary(constructor).secondarySymbols.contains(where: {
                          $0.value["key.usr"] as? String == initializerUSR
                      }),
                      let marker = cursor(tag.marker), Self.isLeafKit(marker, name: "UnsafeUnescapedLeafTag"),
                      let context = cursor(tag.context), Self.isLeafKit(context, name: "LeafContext"),
                      let parameters = cursor(tag.parameters), Self.isLeafKit(parameters, name: "parameters"),
                      let value = cursor(tag.value), Self.isLeafKit(value, name: "string"),
                      let output = cursor(tag.output), Self.isLeafKit(output, name: "string(_:)"),
                      let safeOutput = cursor(tag.safeOutput), Self.isLeafKit(safeOutput, name: "string(_:)"),
                      let field = cursor(tag.field)?["key.usr"] as? String,
                      cursor(tag.condition)?["key.usr"] as? String == field,
                      cursor(tag.assignmentField)?["key.usr"] as? String == field,
                      let initParameter = cursor(tag.initParameter)?["key.usr"] as? String,
                      cursor(tag.initReference)?["key.usr"] as? String == initParameter,
                      let parameter = cursor(tag.parameter)?["key.usr"] as? String,
                      cursor(tag.reference)?["key.usr"] as? String == parameter,
                      reported.insert(tag.value).inserted else { continue }
                violations.append(StyleViolation(
                    ruleDescription: Self.description,
                    severity: configuration.severityConfiguration.severity,
                    location: Location(file: file, byteOffset: ByteCount(tag.value))
                ))
            }
        }
        return violations
    }

    static func isLeafKit(_ response: [String: any SourceKitRepresentable], name: String) -> Bool {
        guard let module = response["key.modulename"] as? String, module == "LeafKit",
              let symbol = response["key.name"] as? String, symbol == name,
              let usr = response["key.usr"] as? String, usr.contains("7LeafKit") else { return false }
        return true
    }
}

final class UnsafeLeafTagDefaultVisitor: SyntaxVisitor {
    struct Candidate {
        let tag: AbsolutePosition
        let marker: AbsolutePosition
        let contextType: AbsolutePosition
        let returnType: AbsolutePosition
        let parameter: AbsolutePosition
        let argument: AbsolutePosition
        let parameters: AbsolutePosition
        let value: AbsolutePosition
        let output: AbsolutePosition
    }

    private(set) var candidates: [Candidate] = []

    override func visitPost(_ node: StructDeclSyntax) {
        guard let inheritance = node.inheritanceClause,
              let marker = inheritance.inheritedTypes.compactMap({ $0.type.as(IdentifierTypeSyntax.self) })
                .first(where: { $0.name.text == "UnsafeUnescapedLeafTag" }) else { return }
        for member in node.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self), method.name.text == "render",
                  !method.modifiers.contains(where: {
                      $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
                  }), method.signature.effectSpecifiers?.asyncSpecifier == nil,
                  method.signature.parameterClause.parameters.count == 1,
                  let parameter = method.signature.parameterClause.parameters.first,
                  parameter.firstName.text == "_", let parameterName = parameter.secondName,
                  let context = parameter.type.as(IdentifierTypeSyntax.self), context.name.text == "LeafContext",
                  let result = method.signature.returnClause?.type.as(IdentifierTypeSyntax.self),
                  result.name.text == "LeafData", let body = method.body, body.statements.count == 1,
                  let statement = body.statements.first?.item,
                  let call = statement.as(ReturnStmtSyntax.self)?.expression?.as(FunctionCallExprSyntax.self) ??
                    statement.as(FunctionCallExprSyntax.self), call.arguments.count == 1,
                  let output = call.calledExpression.as(MemberAccessExprSyntax.self),
                  output.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "LeafData",
                  output.declName.baseName.text == "string",
                  let value = call.arguments.first?.expression.as(MemberAccessExprSyntax.self),
                  value.declName.baseName.text == "string", let index = value.base?.as(SubscriptCallExprSyntax.self),
                  index.arguments.count == 1,
                  index.arguments.first?.expression.is(IntegerLiteralExprSyntax.self) == true,
                  let parameters = index.calledExpression.as(MemberAccessExprSyntax.self),
                  parameters.declName.baseName.text == "parameters",
                  let argument = parameters.base?.as(DeclReferenceExprSyntax.self),
                  argument.baseName.text == parameterName.text else { continue }
            candidates.append(Candidate(tag: node.name.positionAfterSkippingLeadingTrivia,
                                        marker: marker.name.positionAfterSkippingLeadingTrivia,
                                        contextType: context.name.positionAfterSkippingLeadingTrivia,
                                        returnType: result.name.positionAfterSkippingLeadingTrivia,
                                        parameter: parameterName.positionAfterSkippingLeadingTrivia,
                                        argument: argument.baseName.positionAfterSkippingLeadingTrivia,
                                        parameters: parameters.declName.baseName.positionAfterSkippingLeadingTrivia,
                                        value: value.declName.baseName.positionAfterSkippingLeadingTrivia,
                                        output: output.declName.baseName.positionAfterSkippingLeadingTrivia))
        }
    }
}
