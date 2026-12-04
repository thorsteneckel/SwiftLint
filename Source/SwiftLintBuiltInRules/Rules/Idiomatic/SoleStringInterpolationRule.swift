import SourceKittenFramework
import Foundation
import SwiftLintCore
import SwiftSyntax

struct SoleStringInterpolationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "sole_string_interpolation",
        name: "Sole String Interpolation",
        description: "Assign the string value directly when it is the entire interpolated string",
        rationale: """
            Interpolating a single string variable into another standard `String` copies its textual content.
            The analyzer checks assignments and stored bindings, including the resolved `String` initializer
            and interpolation method. Localized text, logging messages and custom interpolation methods can
            attach meaning to the interpolation itself.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            #"func f(_ number: Int) { let text = "\(number)"; print(text) }"#,
            #"func f(_ name: String) { let text = "Hello \(name)"; print(text) }"#,
        ]),
        triggeringExamples: #examples([
            #"func f(_ name: String) { let result = ↓"\(name)"; print(result) }"#,
            #"func f(_ name: String, _ result: inout String) { result = ↓"\(name)" }"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let appends = StandardStringInterpolation.standardAppends(
            in: file, path: path, compilerArguments: compilerArguments
        )
        return visitor.candidates.compactMap { candidate in
            guard candidate.interpolation.resolvesStringValue(
                in: types, standardAppends: appends, path: path, compilerArguments: compilerArguments
            ),
                  candidate.destination.isString(in: types, path: path, arguments: compilerArguments),
                  let variable = StandardStringInterpolation.symbol(
                      at: candidate.name, path: path, compilerArguments: compilerArguments
                  ),
                  variable.kind?.hasPrefix("source.lang.swift.ref.var.") == true else { return nil }
            let position = candidate.interpolation.literal.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension SoleStringInterpolationRule {
    enum Destination {
        case inferred
        case annotated(TokenSyntax)
        case assignment(ExprSyntax)

        init?(_ literal: StringLiteralExprSyntax) {
            if let binding = literal.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
               binding.pattern.is(IdentifierPatternSyntax.self) {
                guard let annotation = binding.typeAnnotation else {
                    self = .inferred
                    return
                }
                guard let type = annotation.type.lastToken(viewMode: .sourceAccurate), type.text == "String"
                else { return nil }
                self = .annotated(type)
            } else if let assignment = literal.parent?.as(InfixOperatorExprSyntax.self),
                      assignment.operator.is(AssignmentExprSyntax.self), assignment.rightOperand.id == literal.id {
                self = .assignment(assignment.leftOperand)
            } else {
                return nil
            }
        }

        func isString(in types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
            switch self {
            case .inferred: true
            case let .assignment(expression): types[expression] == "Swift.String"
            case let .annotated(token):
                StandardStringInterpolation.symbol(at: token, path: path, compilerArguments: arguments)?
                    .value["key.usr"]?.isEqualTo("s:SS") == true
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [(interpolation: StandardStringInterpolation, name: TokenSyntax, destination: Destination)]()

        override func visitPost(_ node: StringLiteralExprSyntax) {
            guard let destination = Destination(node), let interpolation = StandardStringInterpolation(node),
                  node.segments.compactMap({ $0.as(StringSegmentSyntax.self) }).allSatisfy(\.content.text.isEmpty),
                  let name = interpolation.value.as(DeclReferenceExprSyntax.self)?.baseName else { return }
            candidates.append((interpolation, name, destination))
        }
    }
}
