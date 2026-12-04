import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PreferNonzeroBitCountRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_nonzero_bit_count",
        name: "Prefer Nonzero Bit Count",
        description: "Use nonzeroBitCount to count set bits in an unsigned integer",
        rationale: """
            Converting an unsigned integer to binary text and counting its one digits allocates a string.
            Its `nonzeroBitCount` property gives the same answer directly. For a signed value the textual
            representation can omit high set bits. The analyzer checks the operand's resolved unsigned type
            and the standard-library operations before suggesting a change.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            #"func f(_ x: Int) -> Int { String(x, radix: 2).filter { $0 == "1" }.count }"#,
            #"func f(_ x: UInt) -> Int { String(x, radix: 16).filter { $0 == "1" }.count }"#,
            #"func f(_ x: UInt8) -> Int { String(x, radix: 2).filter { $0 == "0" }.count }"#,
            "func f(_ x: UInt32) -> Int { x.nonzeroBitCount }",
        ]),
        triggeringExamples: #examples([
            #"func f(_ x: UInt64) -> Int { ↓String(x, radix: 2).filter { $0 == "1" }.count }"#,
            #"func f(_ x: UInt16) -> Int { ↓String(x, radix: 2).count(where: { "1" == $0 }) }"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard !visitor.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard let type = types[candidate.operand], Self.unsignedTypes.contains(type),
                  candidate.symbols.allSatisfy({ isStandard($0, file: path, compilerArguments: compilerArguments) })
            else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.start))
        }
    }

    private func isStandard(
        _ symbol: (token: TokenSyntax, name: String),
        file: URL,
        compilerArguments: [String]
    ) -> Bool {
        let offset = ByteCount(symbol.token.positionAfterSkippingLeadingTrivia.utf8Offset)
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: offset, arguments: compilerArguments
        )
        guard let info = try? request.sendIfNotDisabled() else { return false }
        return info["key.is_system"]?.isEqualTo(true) == true &&
            info["key.modulename"]?.isEqualTo("Swift") == true && info["key.name"]?.isEqualTo(symbol.name) == true
    }

    private static let unsignedTypes: Set<String> = [
        "Swift.UInt", "Swift.UInt8", "Swift.UInt16", "Swift.UInt32", "Swift.UInt64", "Swift.UInt128",
    ]
}

private extension PreferNonzeroBitCountRule {
    struct Candidate {
        let start: AbsolutePosition
        let operand: ExprSyntax
        let symbols: [(token: TokenSyntax, name: String)]
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: MemberAccessExprSyntax) {
            guard node.declName.baseName.text == "count",
                  let filter = node.base?.as(FunctionCallExprSyntax.self),
                  let member = filter.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "filter" else { return }
            check(filter, member: member, symbol: "filter(_:)", count: node.declName.baseName)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "count" else { return }
            check(node, member: member, symbol: "count(where:)", count: nil)
        }

        private func check(
            _ call: FunctionCallExprSyntax,
            member: MemberAccessExprSyntax,
            symbol: String,
            count: TokenSyntax?
        ) {
            guard !call.hasError, let binary = member.base?.as(FunctionCallExprSyntax.self),
                  binary.arguments.count == 2, let first = binary.arguments.first, first.label == nil,
                  let second = binary.arguments.last, let label = second.label, label.text == "radix",
                  second.expression.as(IntegerLiteralExprSyntax.self)?.literal.text == "2",
                  let closure = call.singlePredicate, let equality = closure.oneDigitEquality else { return }
            var symbols = [
                (label, "init(_:radix:uppercase:)"),
                (member.declName.baseName, symbol),
                (equality, "==(_:_:)"),
            ]
            if let count { symbols.append((count, "count")) }
            candidates.append(Candidate(start: binary.positionAfterSkippingLeadingTrivia, operand: first.expression,
                                        symbols: symbols))
        }
    }
}

private extension FunctionCallExprSyntax {
    var singlePredicate: ClosureExprSyntax? {
        guard additionalTrailingClosures.isEmpty else { return nil }
        if arguments.isEmpty { return trailingClosure }
        guard trailingClosure == nil, let argument = arguments.onlyElement else { return nil }
        return argument.expression.as(ClosureExprSyntax.self)
    }
}

private extension ClosureExprSyntax {
    var oneDigitEquality: TokenSyntax? {
        guard signature?.capture == nil, let statement = statements.onlyElement else { return nil }
        let parameter: String
        switch signature?.parameterClause {
        case nil: parameter = "$0"
        case let .simpleInput(list):
            guard let name = list.onlyElement?.name else { return nil }
            parameter = name.text
        case let .parameterClause(clause):
            guard let item = clause.parameters.onlyElement else { return nil }
            parameter = (item.secondName ?? item.firstName).text
        @unknown default:
            return nil
        }
        let expression = statement.item.as(ReturnStmtSyntax.self)?.expression ?? statement.item.as(ExprSyntax.self)
        guard let comparison = expression?.as(InfixOperatorExprSyntax.self),
              let token = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              token.text == "==" else { return nil }
        let left = comparison.leftOperand
        let right = comparison.rightOperand
        if left.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter,
           right.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "1" { return token }
        if right.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter,
           left.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "1" { return token }
        return nil
    }
}
