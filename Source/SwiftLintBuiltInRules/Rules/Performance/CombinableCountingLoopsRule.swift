import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct CombinableCountingLoopsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "combinable_counting_loops",
        name: "Combinable Counting Loops",
        description: "Consider counting these two independent conditions in one pass over the array",
        rationale: """
            Adjacent loops that only count matches against integer literals can share a traversal. Use a separate if
            for each condition so an element can match both. The analyzer verifies the same immutable array parameter,
            standard integer operations and two distinct local Int counters initialized to zero immediately beforehand.
            Iterators with side effects, dependent predicates and observable operations need their original order.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            """
            func counts(_ xs: [Int], _ ys: [Int]) -> (Int, Int) {
                var ones = 0, twos = 0
                for x in xs where x == 1 { ones += 1 }
                for y in ys where y == 2 { twos += 1 }
                return (ones, twos)
            }
            """,
            """
            func counts(_ xs: [Int]) -> (Int, Int) {
                var ones = 0, others = 0
                for x in xs where x == 1 { ones += 1 }
                for x in xs where x > ones { others += 1 }
                return (ones, others)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func counts(_ xs: [Int]) -> (Int, Int) {
                var positives = 0, atLeastTwo = 0
                for x in xs where x > 0 { positives += 1 }
                ↓for x in xs where x >= 2 { atLeastTwo += 1 }
                return (positives, atLeastTwo)
            }
            """,
            """
            func counts(_ xs: [UInt8]) -> (Int, Int) {
                var low = 0
                var high = 0
                for x in xs { if x < 10 { low += 1 } }
                ↓for byte in xs { if 240 < byte { high += 1 } }
                return (low, high)
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.pairs.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.pairs.compactMap { pair in
            guard pair.isIndependent(types: types, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: pair.second.keyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var pairs = [Pair]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard let body = node.body, body.statements.count >= 3 else { return }
            let items = Array(body.statements)
            for index in 1..<(items.count - 1) {
                guard let first = CountingLoop(items[index]), let second = CountingLoop(items[index + 1]),
                      first.array.baseName.text == second.array.baseName.text,
                      let param = node.signature.parameterClause.parameters.first(where: {
                          ($0.secondName ?? $0.firstName).text == first.array.baseName.text
                      }), param.attributes.isEmpty, param.modifiers.isEmpty, !param.type.is(AttributedTypeSyntax.self),
                      param.ellipsis == nil else { continue }
                var counters = items[index - 1].zeroCounters
                if counters.count == 1, index >= 2 {
                    counters += items[index - 2].zeroCounters
                }
                if let pair = Pair(first, second, array: param.secondName ?? param.firstName, counters: counters) {
                    pairs.append(pair)
                }
            }
        }
    }
}

private struct Pair {
    let first: CountingLoop
    let second: CountingLoop
    let array: TokenSyntax
    let counters: [TokenSyntax]

    init?(_ first: CountingLoop, _ second: CountingLoop, array: TokenSyntax, counters: [TokenSyntax]) {
        guard counters.count == 2, first.counter.baseName.text != second.counter.baseName.text,
              Set(counters.map(\.text)) == [first.counter.baseName.text, second.counter.baseName.text]
        else { return nil }
        self.first = first
        self.second = second
        self.array = array
        self.counters = counters
    }

    func isIndependent(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        let integers: Set<String> = [
            "Swift.Int",
            "Swift.Int8",
            "Swift.Int16",
            "Swift.Int32",
            "Swift.Int64",
            "Swift.Int128",
            "Swift.UInt",
            "Swift.UInt8",
            "Swift.UInt16",
            "Swift.UInt32",
            "Swift.UInt64",
            "Swift.UInt128",
        ]
        return [first, second].allSatisfy { loop in
            guard let elementType = types[loop.element], integers.contains(elementType),
                  types[loop.literal] == elementType,
                  types[loop.array] == "Swift.Array<\(elementType)>", types[loop.counter] == "Swift.Int",
                  let counter = counters.first(where: { $0.text == loop.counter.baseName.text }),
                  loop.array.baseName.refers(to: array, in: path, arguments: arguments),
                  loop.element.baseName.refers(to: loop.binding, in: path, arguments: arguments),
                  loop.counter.baseName.refers(to: counter, in: path, arguments: arguments) else { return false }
            return [loop.comparison, loop.add].allSatisfy {
                $0.refersToStandardLibrarySymbol(named: $0.text + "(_:_:)", in: path, compilerArguments: arguments)
            }
        }
    }
}

private struct CountingLoop {
    let keyword: TokenSyntax
    let array: DeclReferenceExprSyntax
    let binding: TokenSyntax
    let element: DeclReferenceExprSyntax
    let literal: ExprSyntax
    let comparison: TokenSyntax
    let counter: DeclReferenceExprSyntax
    let add: TokenSyntax

    init?(_ item: CodeBlockItemSyntax) {
        guard let loop = item.item.as(ForStmtSyntax.self), loop.tryKeyword == nil, loop.awaitKeyword == nil,
              loop.caseKeyword == nil, loop.typeAnnotation == nil,
              let name = loop.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let source = loop.sequence.as(DeclReferenceExprSyntax.self), let only = loop.body.statements.onlyElement
        else { return nil }
        let condition: ExprSyntax
        let statement: CodeBlockItemSyntax
        if let whereClause = loop.whereClause {
            condition = whereClause.condition
            statement = only
        } else {
            guard let branch = only.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) ??
                      only.item.as(IfExprSyntax.self), branch.elseBody == nil,
                  let expr = branch.conditions.onlyElement?.condition.as(ExprSyntax.self),
                  let body = branch.body.statements.onlyElement else { return nil }
            condition = expr
            statement = body
        }
        guard let test = condition.as(InfixOperatorExprSyntax.self),
              let predicate = test.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["<", ">", "==", "!=", "<=", ">="].contains(predicate.text) else { return nil }
        let operands = [(test.leftOperand, test.rightOperand), (test.rightOperand, test.leftOperand)]
        guard let (value, threshold) = operands.first(where: { $0.1.is(IntegerLiteralExprSyntax.self) }),
              let match = value.as(DeclReferenceExprSyntax.self),
              match.baseName.text == name.text, let update = statement.item.as(InfixOperatorExprSyntax.self),
              let addition = update.operator.as(BinaryOperatorExprSyntax.self)?.operator, addition.text == "+=",
              let total = update.leftOperand.as(DeclReferenceExprSyntax.self),
              update.rightOperand.as(IntegerLiteralExprSyntax.self)?.literal.text == "1" else { return nil }
        keyword = loop.forKeyword
        array = source
        binding = name
        element = match
        literal = threshold
        comparison = predicate
        counter = total
        add = addition
    }
}

private extension CodeBlockItemSyntax {
    var zeroCounters: [TokenSyntax] {
        guard let declaration = item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
              declaration.modifiers.isEmpty, declaration.bindingSpecifier.text == "var" else { return [] }
        let names = declaration.bindings.compactMap { binding -> TokenSyntax? in
            guard binding.accessorBlock == nil,
                  binding.initializer?.value.as(IntegerLiteralExprSyntax.self)?.literal.text == "0" else { return nil }
            return binding.pattern.as(IdentifierPatternSyntax.self)?.identifier
        }
        return names.count == declaration.bindings.count ? names : []
    }
}

private extension TokenSyntax {
    func refers(to declaration: TokenSyntax, in file: URL, arguments: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let offset = info["key.offset"] as? Int64,
              let source = info["key.filepath"] as? String, source == file.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == file.resolvingSymlinksInPath()
        else { return false }
        return offset == declaration.positionAfterSkippingLeadingTrivia.utf8Offset
    }
}
