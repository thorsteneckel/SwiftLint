import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DirectCollectionIterationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "direct_collection_iteration",
        name: "Direct Collection Iteration",
        description: "Iterate over a stable array or integer range without constructing an array for the loop",
        rationale: """
            A standard array needs no conversion to produce the same elements in the same order. Iterating directly
            over an integer range also avoids materializing its elements first. The analyzer accepts immutable local
            bindings, ordinary parameters, and standard ranges between integer literals. Mutable variables can
            represent intentional snapshots. Other sequences can share iterator state or perform effects on each step.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func use(_ values: inout [Int]) { for value in Array(values) { values.append(value) } }",
            "func use<S: Sequence>(_ values: S) { for value in Array(values) { print(value) } }",
            "func use(_ values: [Int]) { for value in values { print(value) } }",
        ]),
        triggeringExamples: #examples([
            "func use(_ values: [Int]) { for value in ↓Array(values) { print(value) } }",
            "func use() { for index in ↓Array(1..<10) { print(index) } }",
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
        let initializers = StandardArrayInitializers.positions(
            in: file, path: path, compilerArguments: compilerArguments
        )
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard initializers.contains(candidate.constructor), let sourceType = types[candidate.source],
                  let resultType = types[candidate.call], resultType.hasPrefix("Swift.Array<"),
                  sourceType == resultType || Self.rangeTypes.contains(sourceType),
                  candidate.isStable(in: file, path: path, arguments: compilerArguments) else { return nil }
            let position = candidate.call.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private static let rangeTypes = Set(["Range", "ClosedRange"].flatMap { range in
        ["Int", "UInt", "Int8", "Int16", "Int32", "Int64", "UInt8", "UInt16", "UInt32", "UInt64"].map {
            "Swift.\(range)<Swift.\($0)>"
        }
    })
}

private extension DirectCollectionIterationRule {
    struct Candidate {
        let call: FunctionCallExprSyntax
        let constructor: AbsolutePosition
        let source: ExprSyntax

        func isStable(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            if let range = source.as(InfixOperatorExprSyntax.self),
               let token = range.operator.as(BinaryOperatorExprSyntax.self)?.operator,
               token.text == "..." || token.text == "..<",
               range.leftOperand.is(IntegerLiteralExprSyntax.self),
               range.rightOperand.is(IntegerLiteralExprSyntax.self) {
                return token.refersToStandardLibrarySymbol(
                    named: "\(token.text)(_:_:)", in: path, compilerArguments: arguments
                )
            }
            guard let reference = source.as(DeclReferenceExprSyntax.self)?.baseName else { return false }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(reference.positionAfterSkippingLeadingTrivia.utf8Offset),
                arguments: arguments
            )
            guard let response = try? request.sendIfNotDisabled(),
                  response["key.filepath"]?.isEqualTo(path.filepath) == true,
                  response["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
                  let offset = response["key.offset"] as? Int64,
                  let token = file.syntaxTree.token(at: AbsolutePosition(utf8Offset: Int(offset))) else { return false }
            if let parameter = token.parent?.as(FunctionParameterSyntax.self) {
                return parameter.attributes.isEmpty && parameter.modifiers.isEmpty &&
                    !parameter.type.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .keyword(.inout) }
            }
            guard let pattern = token.parent?.as(IdentifierPatternSyntax.self),
                  let binding = pattern.parent?.as(PatternBindingSyntax.self), binding.accessorBlock == nil,
                  let declaration = binding.parent?.parent?.as(VariableDeclSyntax.self) else { return false }
            return declaration.bindingSpecifier.tokenKind == .keyword(.let) &&
                declaration.attributes.isEmpty && declaration.modifiers.isEmpty
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: ForStmtSyntax) {
            guard node.tryKeyword == nil, node.awaitKeyword == nil,
                  let call = node.sequence.as(FunctionCallExprSyntax.self), !call.hasError, call.trailingClosure == nil,
                  let argument = call.arguments.onlyElement, argument.label == nil else { return }
            let callee = call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ??
                call.calledExpression
            let name = callee.as(DeclReferenceExprSyntax.self)?.baseName ??
                callee.as(MemberAccessExprSyntax.self)?.declName.baseName
            guard let name, name.text == "Array" else { return }
            candidates.append(Candidate(call: call, constructor: name.positionAfterSkippingLeadingTrivia,
                                        source: argument.expression))
        }
    }
}
