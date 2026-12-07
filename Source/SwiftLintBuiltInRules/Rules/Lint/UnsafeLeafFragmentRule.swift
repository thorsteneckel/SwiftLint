import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct UnsafeLeafFragmentRule: AnalyzerRule {
    var configuration = UnsafeLeafFragmentConfiguration()
    static let description = RuleDescription(
        identifier: "unsafe_leaf_fragment",
        name: "Unsafe Leaf Fragment",
        description: "Review unchecked external text in configured HTML Leaf tag output",
        rationale: """
            Configuring an external LeafContext USR asserts that every parameter index of that context can contain
            external text. The check covers a direct fragment with literal prefix and suffix, a configured tag,
            and a directly indexed parameter. It also checks simple script or quoted attribute interpolation templates
            using a configured HTML-text encoder and verified standard String interpolation overloads. Review is
            requested when attribute or script suitability is not explicitly configured. Attribute encoders only
            suppress review for title, alt, and aria-label. Other attributes and flows remain unverified.
            """,
        kind: .lint, nonTriggeringExamples: #examples(["let html = \"<p>fixed</p>\""]),
        triggeringExamples: [], requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path?.filepath, !compilerArguments.isEmpty,
              let tree = file.foldedSyntaxTree else { return [] }
        let visitor = UnsafeLeafFragmentVisitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        return visitor.candidates.compactMap { candidate in
            func cursor(_ position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
                try? Request.cursorInfoWithoutSymbolGraph(
                    file: path, offset: ByteCount(position), arguments: compilerArguments
                ).sendIfNotDisabled()
            }
            guard let tag = cursor(candidate.tag), let tagUSR = tag["key.usr"] as? String,
                  configuration.htmlTagUSRs.contains(tagUSR),
                  let declaration = cursor(candidate.parameter), let parameterUSR = declaration["key.usr"] as? String,
                  configuration.externalContextUSRs.contains(parameterUSR),
                  let reference = cursor(candidate.reference), (reference["key.usr"] as? String) == parameterUSR,
                  let marker = cursor(candidate.marker), Self.isLeafKit(marker, name: "UnsafeUnescapedLeafTag"),
                  let context = cursor(candidate.contextType), Self.isLeafKit(context, name: "LeafContext"),
                  let returnType = cursor(candidate.returnType), Self.isLeafKit(returnType, name: "LeafData"),
                  let parameters = cursor(candidate.parameters), Self.isLeafKit(parameters, name: "parameters"),
                  let value = cursor(candidate.value), Self.isLeafKit(value, name: "string"),
                  let output = cursor(candidate.output), Self.isLeafKit(output, name: "string(_:)") else { return nil }
            if let encoder = candidate.encoder, let interpolation = candidate.interpolation,
               let literal = candidate.literal {
                guard let encoderInfo = cursor(encoder), let encoderUSR = encoderInfo["key.usr"] as? String,
                      configuration.htmlTextEncoderUSRs.contains(encoderUSR),
                      encoderInfo["key.typename"] as? String == "(String) -> String",
                      let literalInfo = cursor(literal),
                      literalInfo["key.usr"] as? String == "s:SS19stringInterpolationSSs013DefaultStringB0V_tcfc",
                      let interpolationInfo = cursor(interpolation),
                      interpolationInfo["key.usr"] as? String ==
                        "s:s26DefaultStringInterpolationV06appendC0yyxs06CustomB11Convertible" +
                        "Rzs20TextOutputStreamableRzlF"
                else { return nil }
                switch candidate.context {
                case .attribute where configuration.htmlAttributeEncoderUSRs.contains(encoderUSR): return nil
                case .script where configuration.htmlScriptEncoderUSRs.contains(encoderUSR): return nil
                default: break
                }
            }
            for position in candidate.operators {
                guard let operation = cursor(position), let usr = operation["key.usr"] as? String,
                      usr == "s:SS1poiyS2S_SStFZ", let system = operation["key.is_system"],
                      system.isEqualTo(true) else { return nil }
            }
            return StyleViolation(ruleDescription: Self.description,
                                  severity: configuration.severityConfiguration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.value)))
        }
    }

    static func isLeafKit(_ response: [String: any SourceKitRepresentable], name: String) -> Bool {
        guard let module = response["key.modulename"] as? String, module == "LeafKit",
              let symbol = response["key.name"] as? String, symbol == name,
              let usr = response["key.usr"] as? String, usr.contains("7LeafKit") else { return false }
        return true
    }
}

final class UnsafeLeafFragmentVisitor: SyntaxVisitor {
    enum Context {
        case script
        case attribute
        case sensitiveAttribute
    }

    struct Candidate {
        let tag: AbsolutePosition
        let marker: AbsolutePosition
        let contextType: AbsolutePosition
        let returnType: AbsolutePosition
        let parameter: AbsolutePosition
        let reference: AbsolutePosition
        let parameters: AbsolutePosition
        let value: AbsolutePosition
        let output: AbsolutePosition
        let operators: [AbsolutePosition]
        let encoder: AbsolutePosition?
        let interpolation: AbsolutePosition?
        let literal: AbsolutePosition?
        let context: Context?
    }

    private(set) var candidates: [Candidate] = []

    override func visitPost(_ node: StructDeclSyntax) {
        guard let marker = node.inheritanceClause?.inheritedTypes.compactMap({ $0.type.as(IdentifierTypeSyntax.self) })
            .first(where: { $0.name.text == "UnsafeUnescapedLeafTag" }) else { return }
        collectEncodedInterpolations(in: node, marker: marker)
        for member in node.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self), method.name.text == "render",
                  !method.modifiers.contains(where: {
                      $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
                  }), method.signature.effectSpecifiers?.asyncSpecifier == nil,
                  method.signature.parameterClause.parameters.count == 1,
                  let parameter = method.signature.parameterClause.parameters.first, parameter.firstName.text == "_",
                  let parameterName = parameter.secondName,
                  let context = parameter.type.as(IdentifierTypeSyntax.self), context.name.text == "LeafContext",
                  let result = method.signature.returnClause?.type.as(IdentifierTypeSyntax.self),
                  result.name.text == "LeafData", let body = method.body, body.statements.count == 1,
                  let statement = body.statements.first?.item,
                  let call = statement.as(ReturnStmtSyntax.self)?.expression?.as(FunctionCallExprSyntax.self) ??
                    statement.as(FunctionCallExprSyntax.self), call.arguments.count == 1,
                  let output = call.calledExpression.as(MemberAccessExprSyntax.self),
                  output.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "LeafData",
                  output.declName.baseName.text == "string",
                  let outer = call.arguments.first?.expression.as(InfixOperatorExprSyntax.self),
                  let outerOp = outer.operator.as(BinaryOperatorExprSyntax.self), outerOp.operator.text == "+",
                  let suffix = outer.rightOperand.as(StringLiteralExprSyntax.self),
                  suffix.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }),
                  let inner = outer.leftOperand.as(InfixOperatorExprSyntax.self),
                  let innerOp = inner.operator.as(BinaryOperatorExprSyntax.self), innerOp.operator.text == "+",
                  let prefix = inner.leftOperand.as(StringLiteralExprSyntax.self),
                  prefix.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }),
                  let unwrapped = inner.rightOperand.as(ForceUnwrapExprSyntax.self),
                  let value = unwrapped.expression.as(MemberAccessExprSyntax.self),
                  value.declName.baseName.text == "string",
                  let index = value.base?.as(SubscriptCallExprSyntax.self), index.arguments.count == 1,
                  index.arguments.first?.expression.is(IntegerLiteralExprSyntax.self) == true,
                  let parameters = index.calledExpression.as(MemberAccessExprSyntax.self),
                  parameters.declName.baseName.text == "parameters",
                  let reference = parameters.base?.as(DeclReferenceExprSyntax.self),
                  reference.baseName.text == parameterName.text else { continue }
            candidates.append(Candidate(
                tag: node.name.positionAfterSkippingLeadingTrivia,
                marker: marker.name.positionAfterSkippingLeadingTrivia,
                contextType: context.name.positionAfterSkippingLeadingTrivia,
                returnType: result.name.positionAfterSkippingLeadingTrivia,
                parameter: parameterName.positionAfterSkippingLeadingTrivia,
                reference: reference.baseName.positionAfterSkippingLeadingTrivia,
                parameters: parameters.declName.baseName.positionAfterSkippingLeadingTrivia,
                value: value.declName.baseName.positionAfterSkippingLeadingTrivia,
                output: output.declName.baseName.positionAfterSkippingLeadingTrivia,
                operators: [
                    innerOp.operator.positionAfterSkippingLeadingTrivia,
                    outerOp.operator.positionAfterSkippingLeadingTrivia,
                ],
                encoder: nil, interpolation: nil, literal: nil, context: nil
            ))
        }
    }

    private func collectEncodedInterpolations(in node: StructDeclSyntax, marker: IdentifierTypeSyntax) {
        for member in node.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self), method.name.text == "render",
                  !method.modifiers.contains(where: {
                      $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
                  }), method.signature.effectSpecifiers?.asyncSpecifier == nil,
                  let parameter = method.signature.parameterClause.parameters.onlyElement,
                  parameter.firstName.text == "_",
                  let parameterName = parameter.secondName,
                  let context = parameter.type.as(IdentifierTypeSyntax.self), context.name.text == "LeafContext",
                  let result = method.signature.returnClause?.type.as(IdentifierTypeSyntax.self),
                  result.name.text == "LeafData", let body = method.body, body.statements.count == 1,
                  let statement = body.statements.first?.item,
                  let call = statement.as(ReturnStmtSyntax.self)?.expression?.as(FunctionCallExprSyntax.self) ??
                    statement.as(FunctionCallExprSyntax.self), call.arguments.count == 1,
                  let output = call.calledExpression.as(MemberAccessExprSyntax.self),
                  output.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "LeafData",
                  output.declName.baseName.text == "string",
                  let literal = call.arguments.first?.expression.as(StringLiteralExprSyntax.self),
                  literal.openingPounds == nil, literal.segments.count == 3,
                  let prefix = literal.segments.first?.as(StringSegmentSyntax.self),
                  let expression = literal.segments.dropFirst().first?.as(ExpressionSegmentSyntax.self),
                  let suffix = literal.segments.last?.as(StringSegmentSyntax.self),
                  let unsafeContext = Self.simpleContext(prefix: prefix.content.text, suffix: suffix.content.text),
                  let argument = expression.expressions.onlyElement, argument.label == nil,
                  let encoderCall = argument.expression.as(FunctionCallExprSyntax.self),
                  let encoder = encoderCall.calledExpression.as(DeclReferenceExprSyntax.self),
                  let encoderArgument = encoderCall.arguments.onlyElement, encoderArgument.label == nil,
                  encoderCall.trailingClosure == nil,
                  let unwrapped = encoderArgument.expression.as(ForceUnwrapExprSyntax.self),
                  let value = unwrapped.expression.as(MemberAccessExprSyntax.self),
                  value.declName.baseName.text == "string",
                  let index = value.base?.as(SubscriptCallExprSyntax.self), index.arguments.count == 1,
                  index.arguments.first?.expression.is(IntegerLiteralExprSyntax.self) == true,
                  let parameters = index.calledExpression.as(MemberAccessExprSyntax.self),
                  parameters.declName.baseName.text == "parameters",
                  let reference = parameters.base?.as(DeclReferenceExprSyntax.self),
                  reference.baseName.text == parameterName.text else { continue }
            candidates.append(Candidate(
                tag: node.name.positionAfterSkippingLeadingTrivia,
                marker: marker.name.positionAfterSkippingLeadingTrivia,
                contextType: context.name.positionAfterSkippingLeadingTrivia,
                returnType: result.name.positionAfterSkippingLeadingTrivia,
                parameter: parameterName.positionAfterSkippingLeadingTrivia,
                reference: reference.baseName.positionAfterSkippingLeadingTrivia,
                parameters: parameters.declName.baseName.positionAfterSkippingLeadingTrivia,
                value: value.declName.baseName.positionAfterSkippingLeadingTrivia,
                output: output.declName.baseName.positionAfterSkippingLeadingTrivia,
                operators: [], encoder: encoder.baseName.positionAfterSkippingLeadingTrivia,
                interpolation: expression.leftParen.positionAfterSkippingLeadingTrivia,
                literal: expression.backslash.positionAfterSkippingLeadingTrivia, context: unsafeContext
            ))
        }
    }

    /// Accept only complete, unambiguous templates. The separator cannot occur in either fragment.
    static func simpleContext(prefix: String, suffix: String) -> Context? {
        let separator = "\u{0}"
        guard !prefix.contains(separator), !suffix.contains(separator) else { return nil }
        let template = prefix + separator + suffix
        let patterns = [
            #"\A[A-Za-z0-9 ]*<script>\x00</script>[A-Za-z0-9 ]*\z"#,
            #"\A[A-Za-z0-9 ]*<([A-Za-z][A-Za-z0-9-]*) ([A-Za-z][A-Za-z0-9-]*)=(['\"])\x00\3>"# +
                #"[A-Za-z0-9 ]*</\1>[A-Za-z0-9 ]*\z"#,
        ]
        let range = NSRange(template.startIndex..<template.endIndex, in: template)
        for (index, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            if let match = regex.firstMatch(in: template, range: range) {
                if index == 0 {
                    return .script
                }
                guard let attributeRange = Range(match.range(at: 2), in: template) else { return nil }
                let attribute = template[attributeRange].lowercased()
                return ["title", "alt", "aria-label"].contains(attribute) ? .attribute : .sensitiveAttribute
            }
        }
        return nil
    }
}
