import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct GroupedMultilineClosureChainRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "grouped_multiline_closure_chain",
        name: "Grouped Multiline Closure Chain",
        description: "Start the next array operation on its own line after grouped multiline closure stages",
        rationale: """
            A long array transformation can stay in one expression while its operations remain easy to follow.
            After two multiline closure stages in a parenthesized chain, place successive short method calls
            on separate lines. The analyzer resolves the concrete array input and its standard Swift methods.
            The rule allows compact closures and does not require names for intermediate results.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            """
            func ordered(_ items: [Int]) -> [Int] {
                (items.map { value in
                    value + 1
                }).filter { value in
                    value > 0
                }
                .sorted()
                .map { $0 * 2 }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func ordered(_ items: [Int]) -> [Int] {
                (items.map { value in
                    value + 1
                }).filter { value in
                    value > 0
                }
                .sorted()↓.map { $0 * 2 }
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
        let visitor = Visitor(converter: file.locationConverter)
        visitor.walk(file.syntaxTree)
        guard visitor.chains.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        var standard = [Int: Bool]()
        return visitor.chains.compactMap { chain in
            guard let type = types[chain.input],
                  ["Swift.Array<", "Swift.ArraySlice<", "Swift.ContiguousArray<"].contains(where: type.hasPrefix),
                  chain.methods.allSatisfy({ token in
                      let offset = token.positionAfterSkippingLeadingTrivia.utf8Offset
                      if let cached = standard[offset] {
                          return cached
                      }
                      let request = Request.cursorInfoWithoutSymbolGraph(
                          file: path.filepath, offset: ByteCount(offset), arguments: compilerArguments
                      )
                      let symbol = try? request.sendIfNotDisabled()
                      let isStandard = symbol?["key.is_system"]?.isEqualTo(true) == true &&
                          symbol?["key.modulename"]?.isEqualTo("Swift") == true &&
                          symbol?["key.kind"]?.isEqualTo("source.lang.swift.ref.function.method.instance") == true
                      standard[offset] = isStandard
                      return isStandard
                  }) else { return nil }
            let location = Location(file: file, position: chain.dot.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        let converter: SourceLocationConverter
        var chains = [GroupedChain]()

        init(converter: SourceLocationConverter) {
            self.converter = converter
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let chain = GroupedChain(node, converter: converter) {
                chains.append(chain)
            }
        }
    }
}

private struct GroupedChain {
    let input: ExprSyntax
    let dot: TokenSyntax
    let methods: [TokenSyntax]

    init?(_ call: FunctionCallExprSyntax, converter: SourceLocationConverter) {
        func line(_ position: AbsolutePosition) -> Int { converter.location(for: position).line }
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let receiver = member.base,
              let previous = receiver.as(FunctionCallExprSyntax.self),
              let previousMember = previous.calledExpression.as(MemberAccessExprSyntax.self),
              line(previousMember.period.positionAfterSkippingLeadingTrivia) ==
                line(receiver.endPositionBeforeTrailingTrivia),
              line(receiver.endPositionBeforeTrailingTrivia) == line(member.period.positionAfterSkippingLeadingTrivia),
              !receiver.trailingTrivia.containsComments, !member.period.leadingTrivia.containsComments
        else { return nil }
        var current = receiver
        var methods = [member.declName.baseName]
        var grouped = false
        var multiline = 0
        while true {
            if let tuple = current.as(TupleExprSyntax.self), let element = tuple.elements.onlyElement,
               element.label == nil {
                if element.expression.is(FunctionCallExprSyntax.self) {
                    grouped = true
                }
                current = element.expression
                continue
            }
            guard let step = current.as(FunctionCallExprSyntax.self),
                  let method = step.calledExpression.as(MemberAccessExprSyntax.self), let base = method.base
            else { break }
            methods.append(method.declName.baseName)
            if let closure = step.trailingClosure ?? step.arguments.last?.expression.as(ClosureExprSyntax.self),
               line(closure.leftBrace.positionAfterSkippingLeadingTrivia) <
                line(closure.rightBrace.positionAfterSkippingLeadingTrivia) {
                multiline += 1
            }
            current = base
        }
        guard grouped, multiline >= 2 else { return nil }
        self.methods = methods
        dot = member.period
        input = current
    }
}
