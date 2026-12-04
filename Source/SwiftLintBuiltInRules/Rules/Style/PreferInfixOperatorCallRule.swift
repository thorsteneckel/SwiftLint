import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PreferInfixOperatorCallRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_infix_operator_call",
        name: "Prefer Infix Operator Call",
        description: "Use infix notation when directly applying a standard binary operator to two operands",
        rationale: """
            A direct call such as (+)(left, right) can be written as left + right. Preserve grouping when the
            operands or the enclosing expression contain other operators. The analyzer uses the compiler's
            resolved declaration to identify an infix operator from the Swift standard library. It skips unresolved
            references, operators passed to higher-order functions, and operators that delay their right operand.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func sum(_ a: Int, _ b: Int) -> Int { a + b }",
            "func sum(_ values: [Int]) -> Int { values.reduce(0, +) }",
            "func add() -> (Int, Int) -> Int { (+) }",
            "func run(_ op: (Int, Int) -> Int) -> Int { op(1, 2) }",
            "func test(_ a: Bool, _ b: Bool) -> Bool { (&&)(a, b) }",
            "struct N { static func + (left: N, right: N) -> N { left } }; func add(_ n: N) -> N { (+)(n, n) }",
        ]),
        triggeringExamples: #examples([
            "func sum(_ a: Int, _ b: Int) -> Int { (↓+)(a, b) }",
            "func compare(_ a: Int, _ b: Int) -> Bool { (↓==)(a, b) }",
            "func scaled(_ a: Int, _ b: Int) -> Int { (↓*)(a + 1, b) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let positions = Visitor(viewMode: .sourceAccurate).walk(tree: file.syntaxTree, handler: \.positions)
        return positions.compactMap { position in
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position.utf8Offset), arguments: compilerArguments
            )
            guard let response = try? request.sendIfNotDisabled() else { return nil }
            let declaration = SourceKittenDictionary(response)
            guard declaration.moduleName == "Swift",
                  declaration.kind == "source.lang.swift.ref.function.operator.infix",
                  response["key.is_system"]?.isEqualTo(true) == true else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var positions = [AbsolutePosition]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.arguments.count == 2, node.arguments.allSatisfy({ $0.label == nil }),
                  node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty,
                  let operand = node.calledExpression.operatorReference,
                  case let .binaryOperator(spelling) = operand.tokenKind, !["&&", "||", "??"].contains(spelling)
            else { return }
            positions.append(operand.positionAfterSkippingLeadingTrivia)
        }
    }
}

private extension ExprSyntax {
    var operatorReference: TokenSyntax? {
        guard let element = `as`(TupleExprSyntax.self)?.elements.onlyElement,
              element.trailingComma == nil, element.label == nil else { return nil }
        return element.expression.as(DeclReferenceExprSyntax.self)?.baseName ?? element.expression.operatorReference
    }
}
